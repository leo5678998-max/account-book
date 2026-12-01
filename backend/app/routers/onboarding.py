from typing import List
from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from ..core.database import get_db
from ..models import User
from ..schemas import (
    PaymentMethodItem,
    PaymentMethodListUpdate,
    AppModeUpdateRequest,
    OnboardingCompleteRequest,
    OnboardingStateResponse,
)
from ..services.auth_service import get_current_user
from ..services.onboarding_service import (
    get_onboarding_state,
    update_app_mode,
    complete_onboarding_setup,
    get_payment_methods_raw,
    save_payment_methods,
)

router = APIRouter(tags=["Onboarding & Payment Methods"])


@router.get("/api/onboarding/state", response_model=OnboardingStateResponse)
def read_onboarding_state(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """讀取當前使用者的初始設定狀態、記帳模式與支付方式映射表"""
    return get_onboarding_state(db, user_id=current_user.id)


@router.post("/api/onboarding/mode", response_model=OnboardingStateResponse)
def change_app_mode(
    req: AppModeUpdateRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """切換記帳模式（EXPENSE_ONLY 單純記支出 / FULL_ASSET 詳細監控資產）"""
    return update_app_mode(db, user_id=current_user.id, raw_mode=req.app_mode)


@router.post("/api/onboarding/complete", response_model=OnboardingStateResponse)
def finish_onboarding_wizard(
    req: OnboardingCompleteRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """完成首次啟用引導精靈並一次性儲存模式、月薪與支付方式扣款映射"""
    return complete_onboarding_setup(db, user_id=current_user.id, req=req)


@router.get("/api/payment-methods", response_model=List[PaymentMethodItem])
def list_payment_methods(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """取得使用者的支付方式與扣款帳戶映射表"""
    raw_items = get_payment_methods_raw(db, user_id=current_user.id)
    return [PaymentMethodItem(**item) for item in raw_items]


@router.put("/api/payment-methods", response_model=List[PaymentMethodItem])
def replace_payment_methods(
    req: PaymentMethodListUpdate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """更新並儲存使用者的支付方式與扣款帳戶映射表"""
    return save_payment_methods(db, user_id=current_user.id, items=req.payment_methods)
