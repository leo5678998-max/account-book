import json
from datetime import datetime, date
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, Request, UploadFile, File, Form
from sqlalchemy.orm import Session

from ..core.database import get_db
from ..core.time_utils import taipei_now
from ..models import User, Bill, Account, Transaction
from ..schemas import (
    BillCreate,
    BillUpdate,
    BillResponse,
    DocumentParseResponse,
    StatementLineItem,
    SalaryApplyRequest,
    BatchSaveRequest,
    BatchSaveResponse,
    BatchSaveResultItem,
    ReconciliationOverview,
    ReconciliationCheckRequest,
    ReconciliationClearRequest,
    ReconciliationQuickAddRequest,
    ReconciliationVerifyOnlyRequest,
)
from ..services.accounting_service import (
    get_setting,
    get_default_debit_account,
    execute_bill_payment,
    apply_salary_income
)
from ..services.reconciliation_service import (
    get_bill_reconciliation_overview,
    batch_update_reconciliation_checks,
    quick_add_reconciliation_transaction,
    execute_bill_reconciliation_settlement,
    verify_bill_without_payment,
    reopen_bill_reconciliation,
)
from ..services.auth_service import get_current_user
from ..services.rate_limiter import (
    AI_MAX_REQUESTS,
    AI_WINDOW_SECONDS,
    BUCKET_AI,
    enforce_rate_limit,
)
from ..services.integrations.ai_parser import parse_document_with_gemini
# [相容保留 / 潛在 Dead Code] 舊版星展本地解析器已停用，單據辨識全面改由純 Gemini AI 辨識
# from ..services.integrations.dbs_parser import parse_dbs_pdf
from ..services.scheduler import sync_bills_from_gmail, execute_auto_debits
from ..services.category_memory_service import lookup_learned_category

router = APIRouter(tags=["Bills & Sync"])


@router.get("/api/bills", response_model=List[BillResponse])
def get_bills(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    return db.query(Bill).filter(
        Bill.user_id == current_user.id
    ).order_by(Bill.due_date.desc()).all()


@router.post("/api/bills", response_model=BillResponse)
def create_bill(
    bill_in: BillCreate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    bill = Bill(**bill_in.dict(), user_id=current_user.id)
    if not bill.debit_account_id:
        default_acc = get_default_debit_account(db, user_id=current_user.id)
        if default_acc:
            bill.debit_account_id = default_acc.id

    db.add(bill)
    db.commit()
    db.refresh(bill)
    return bill


@router.put("/api/bills/{bill_id}", response_model=BillResponse)
def update_bill(
    bill_id: int,
    bill_in: BillUpdate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    bill = db.query(Bill).filter(
        Bill.id == bill_id,
        Bill.user_id == current_user.id
    ).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到該帳單")

    update_data = bill_in.dict(exclude_unset=True)
    for field, val in update_data.items():
        setattr(bill, field, val)

    db.commit()
    db.refresh(bill)
    return bill


@router.delete("/api/bills/{bill_id}")
def delete_bill(
    bill_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    bill = db.query(Bill).filter(
        Bill.id == bill_id,
        Bill.user_id == current_user.id
    ).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到該帳單")
    db.delete(bill)
    db.commit()
    return {"status": "success", "message": "帳單已刪除"}


@router.post("/api/bills/{bill_id}/pay")
def manual_pay_bill(
    bill_id: int,
    account_id: Optional[int] = None,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """手動立即為特定帳單執行扣款"""
    bill = db.query(Bill).filter(
        Bill.id == bill_id,
        Bill.user_id == current_user.id
    ).first()
    if not bill:
        raise HTTPException(status_code=404, detail="帳單不存在")
    if bill.status == "PAID":
        raise HTTPException(status_code=400, detail="該帳單已完成扣款")

    acc = execute_bill_payment(db, bill, account_id=account_id, is_auto=False, user_id=current_user.id)
    return {"status": "success", "message": f"已從【{acc.name}】扣除 NT$ {bill.total_amount:,.0f}"}


@router.get("/api/bills/{bill_id}/reconciliation", response_model=ReconciliationOverview)
def get_bill_reconciliation(
    bill_id: int,
    credit_account_id: Optional[int] = None,
    start_date: Optional[date] = None,
    end_date: Optional[date] = None,
    include_all: bool = False,
    save_range: bool = False,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """取得特定帳單的月底對帳總覽與候選交易清單；save_range=true 時將指定區間保存為該帳單週期"""
    return get_bill_reconciliation_overview(
        db=db,
        bill_id=bill_id,
        user_id=current_user.id,
        credit_account_id=credit_account_id,
        start_date=start_date,
        end_date=end_date,
        include_all_accounts=include_all,
        save_range=save_range,
    )


@router.post("/api/bills/{bill_id}/reconciliation/check")
def check_bill_transactions(
    bill_id: int,
    req: ReconciliationCheckRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """批次勾選或取消對帳標記"""
    return batch_update_reconciliation_checks(
        db=db,
        bill_id=bill_id,
        user_id=current_user.id,
        transaction_ids=req.transaction_ids,
        is_reconciled=req.is_reconciled
    )


@router.post("/api/bills/{bill_id}/reconciliation/quick-add")
def quick_add_bill_tx(
    bill_id: int,
    req: ReconciliationQuickAddRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """在對帳畫面快捷補登漏記明細"""
    return quick_add_reconciliation_transaction(
        db=db,
        bill_id=bill_id,
        user_id=current_user.id,
        req=req
    )


@router.post("/api/bills/{bill_id}/reconciliation/settle")
def settle_and_clear_bill(
    bill_id: int,
    req: ReconciliationClearRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """一鍵核銷結算並扣繳帳單"""
    return execute_bill_reconciliation_settlement(
        db=db,
        bill_id=bill_id,
        user_id=current_user.id,
        debit_account_id=req.debit_account_id,
        credit_account_id=req.credit_account_id,
        reconciled_transaction_ids=req.reconciled_transaction_ids,
        settlement_mode=req.settlement_mode,
        note=req.note
    )


@router.post("/api/bills/{bill_id}/reconciliation/verify-only")
def verify_bill_only(
    bill_id: int,
    req: ReconciliationVerifyOnlyRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """純核對結案：確認帳單消費明細無誤並標記 VERIFIED，不執行重複扣款"""
    return verify_bill_without_payment(
        db=db,
        bill_id=bill_id,
        user_id=current_user.id,
        reconciled_transaction_ids=req.reconciled_transaction_ids,
        note=req.note
    )


@router.post("/api/bills/{bill_id}/reconciliation/reopen")
def reopen_bill_check(
    bill_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """重新開啟已核對之帳單供再次比對"""
    return reopen_bill_reconciliation(
        db=db,
        bill_id=bill_id,
        user_id=current_user.id
    )


@router.post("/api/ai/parse-document", response_model=DocumentParseResponse)
async def parse_document(
    request: Request,
    file: UploadFile = File(...),
    password: Optional[str] = Form(None),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """接收 PDF 或圖片，使用該使用者專屬的 Gemini API Key 自動辨識信用卡帳單或薪資單"""
    enforce_rate_limit(
        request,
        BUCKET_AI,
        AI_MAX_REQUESTS,
        AI_WINDOW_SECONDS,
        extra_key=f"u{current_user.id}",
    )
    file_bytes = await file.read()
    # 嚴格使用當前登入使用者自己的 Gemini API Key (不與他人共用)
    gemini_key = get_setting(db, "GEMINI_API_KEY", "", user_id=current_user.id).strip()

    pwd_candidates = []
    if password and password.strip():
        pwd_candidates.append(password.strip())

    id_card_pwd = get_setting(db, "ID_CARD_PASSWORD", "", user_id=current_user.id)
    if id_card_pwd:
        pwd_candidates.append(id_card_pwd.strip())

    dbs_pwd = get_setting(db, "DBS_PDF_PASSWORD", "", user_id=current_user.id)
    if dbs_pwd:
        pwd_candidates.append(dbs_pwd.strip())

    # 單據辨識功能全面改為「純 AI 智能辨識」，支援所有各家銀行信用卡帳單、日常發票與薪資單
    if not gemini_key:
        raise HTTPException(
            status_code=400,
            detail="系統單據辨識已全面升級為「純 AI 智能辨識」。請先至右上角【設定】填入您個人的 Gemini API Key (可於 Google AI Studio 免費申請)，即可啟用 AI 多模態辨識。"
        )

    res = parse_document_with_gemini(
        file_bytes=file_bytes,
        filename=file.filename,
        api_key=gemini_key,
        password=pwd_candidates
    )

    if not res.get("success"):
        raise HTTPException(
            status_code=400,
            detail=res.get("error", "AI 辨識單據未成功，請確認檔案內容或 PDF 解密密碼是否正確。")
        )

    raw_stmt_items = res.get("statement_items") or []
    stmt_models = []
    for it in raw_stmt_items:
        if not isinstance(it, dict):
            continue
        item_obj = StatementLineItem(**it)
        learned_item_cat = lookup_learned_category(db, user_id=current_user.id, description=item_obj.description)
        if learned_item_cat:
            item_obj.category = learned_item_cat
        stmt_models.append(item_obj)

    doc_type_parsed = res.get("document_type", "CREDIT_CARD_BILL")
    resolved_cat = res.get("category")
    if doc_type_parsed == "EXPENSE_RECEIPT":
        learned_doc_cat = lookup_learned_category(
            db,
            user_id=current_user.id,
            description=res.get("description"),
            merchant=res.get("bank_or_company"),
        )
        if learned_doc_cat:
            resolved_cat = learned_doc_cat

    return DocumentParseResponse(
        success=True,
        document_type=doc_type_parsed,
        bank_or_company=res.get("bank_or_company", "未知機構"),
        statement_month=res.get("statement_month"),
        total_amount=float(res.get("total_amount", 0.0)),
        minimum_amount=float(res.get("minimum_amount", 0.0)),
        due_date=res.get("due_date"),
        statement_date=res.get("statement_date"),
        statement_start_date=res.get("statement_start_date"),
        category=resolved_cat,
        description=res.get("description"),
        notes=res.get("notes"),
        confidence_summary=res.get("confidence_summary"),
        raw_snippet=res.get("raw_snippet"),
        currency=res.get("currency", "TWD"),
        original_amount=res.get("original_amount"),
        exchange_rate=res.get("exchange_rate", 1.0),
        statement_items=stmt_models,
    )

    # [相容保留 / 潛在 Dead Code] 舊版星展銀行本地 PDF 正規表達式解析備用邏輯已停用，系統已全面改用純 Gemini AI 多模態辨識。
    # if file.filename.lower().endswith(".pdf"):
    #     fallback_pwd = password or dbs_pwd or id_card_pwd
    #     local_res = parse_dbs_pdf(file_bytes, fallback_pwd)
    #     ...


@router.post("/api/salary/apply")
def apply_salary(
    req: SalaryApplyRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """當辨識為薪資單時，更新每月月薪設定，並可選自動記錄一筆薪資入帳"""
    tx_id = apply_salary_income(db, req, user_id=current_user.id)
    return {
        "status": "success",
        "message": f"每月月薪已更新為 NT$ {req.salary_amount:,.0f}" + ("，並已記錄入帳" if tx_id else "")
    }


@router.post("/api/sync/gmail")
def trigger_gmail_sync(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """手動點擊觸發信箱 (IMAP 應用程式密碼 / Gmail) 帳單抓取"""
    return sync_bills_from_gmail(db, user_id=current_user.id)


@router.post("/api/sync/auto-debit")
def trigger_auto_debit(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """手動觸發到期帳單扣款檢驗"""
    return execute_auto_debits(db, user_id=current_user.id)


@router.post("/api/ai/batch-save", response_model=BatchSaveResponse)
def batch_save_documents(
    req: BatchSaveRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """批次儲存經 AI 辨識確認的多筆單據（日常發票記帳、信用卡帳單、薪資單）"""
    results = []
    saved_count = 0
    failed_count = 0
    default_acc = get_default_debit_account(db, user_id=current_user.id)
    first_acc = db.query(Account).filter(Account.user_id == current_user.id).first()

    for item in req.items:
        try:
            doc_type = (item.document_type or "EXPENSE_RECEIPT").upper()
            target_acc_id = item.account_id or (default_acc.id if default_acc else (first_acc.id if first_acc else None))
            
            # 處理日期字串
            parsed_date = None
            if item.date:
                try:
                    parsed_date = datetime.strptime(item.date[:10], "%Y-%m-%d")
                except Exception:
                    parsed_date = taipei_now()
            else:
                parsed_date = taipei_now()

            if doc_type == "CREDIT_CARD_BILL":
                due_d = parsed_date.date()
                stmt_d = None
                if item.statement_date:
                    try:
                        stmt_d = datetime.strptime(item.statement_date[:10], "%Y-%m-%d").date()
                    except Exception:
                        stmt_d = None

                stmt_start_d = None
                if item.statement_start_date:
                    try:
                        stmt_start_d = datetime.strptime(item.statement_start_date[:10], "%Y-%m-%d").date()
                    except Exception:
                        stmt_start_d = None

                stmt_json = None
                if item.statement_items:
                    stmt_dicts = [
                        s.model_dump() if hasattr(s, "model_dump") else s.dict()
                        for s in item.statement_items
                    ]
                    stmt_json = json.dumps(stmt_dicts, ensure_ascii=False)

                bill = Bill(
                    user_id=current_user.id,
                    bank_name=item.bank_or_company or "信用卡",
                    statement_month=item.statement_month,
                    due_date=due_d,
                    statement_date=stmt_d,
                    statement_start_date=stmt_start_d,
                    total_amount=float(item.total_amount),
                    minimum_amount=float(item.minimum_amount or 0.0),
                    status="PENDING",
                    debit_account_id=target_acc_id,
                    statement_items_json=stmt_json,
                )
                db.add(bill)
                db.commit()
                db.refresh(bill)
                saved_count += 1
                results.append(BatchSaveResultItem(
                    success=True,
                    message=f"已成功建立 {bill.bank_name} 待繳帳單",
                    document_type=doc_type,
                    amount=bill.total_amount,
                    description=item.description or bill.bank_name
                ))

            elif doc_type == "SALARY_SLIP":
                salary_req = SalaryApplyRequest(
                    salary_amount=float(item.total_amount),
                    statement_month=item.statement_month,
                    company_name=item.bank_or_company,
                    record_transaction=True,
                    account_id=target_acc_id
                )
                tx_id = apply_salary_income(db, salary_req, user_id=current_user.id)
                saved_count += 1
                results.append(BatchSaveResultItem(
                    success=True,
                    message=f"已更新月薪 NT$ {item.total_amount:,.0f} 並記錄薪資入帳",
                    document_type=doc_type,
                    amount=item.total_amount,
                    description=item.description or f"{item.bank_or_company or '公司'} 薪資"
                ))

            else:
                # 預設為日常消費發票/收據 (EXPENSE_RECEIPT)
                if not target_acc_id:
                    raise Exception("找不到可扣款的資產帳戶，請先至【帳戶管理】建立帳戶")

                acc = db.query(Account).filter(Account.id == target_acc_id, Account.user_id == current_user.id).first()
                if not acc:
                    raise Exception(f"扣款帳戶不存在 (ID: {target_acc_id})")

                acc.balance -= float(item.total_amount)
                desc = item.description or f"{item.bank_or_company or '消費'} 支出"
                if item.currency and item.currency != "TWD" and item.original_amount:
                    desc += f" (原幣 {item.currency} {item.original_amount:,.2f})"

                final_cat = item.category or "其他"
                if final_cat == "其他":
                    learned_cat = lookup_learned_category(
                        db,
                        user_id=current_user.id,
                        description=desc,
                        merchant=item.bank_or_company,
                    )
                    if learned_cat:
                        final_cat = learned_cat

                tx = Transaction(
                    user_id=current_user.id,
                    date=parsed_date,
                    amount=float(item.total_amount),
                    tx_type="EXPENSE",
                    account_id=acc.id,
                    category=final_cat,
                    description=desc
                )
                db.add(tx)
                db.commit()
                db.refresh(tx)
                saved_count += 1
                results.append(BatchSaveResultItem(
                    success=True,
                    message=f"已成功記錄支出 NT$ {item.total_amount:,.0f}（自 {acc.name} 扣除）",
                    document_type=doc_type,
                    amount=item.total_amount,
                    description=desc
                ))

        except Exception as err:
            db.rollback()
            failed_count += 1
            results.append(BatchSaveResultItem(
                success=False,
                message=f"儲存失敗: {str(err)}",
                document_type=item.document_type or "UNKNOWN",
                amount=item.total_amount,
                description=item.description or item.bank_or_company
            ))

    return BatchSaveResponse(
        total=len(req.items),
        saved_count=saved_count,
        failed_count=failed_count,
        results=results
    )
