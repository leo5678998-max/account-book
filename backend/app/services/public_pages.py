"""公開頁面 HTML 產生器：提供 Google OAuth 同意畫面驗證所需之應用程式首頁、隱私權政策與服務條款。"""

APP_DISPLAY_TITLE = "Account-book｜英雄記帳"
CONTACT_EMAIL = "leo5678998@gmail.com"
BASE_STYLE = """
<style>
  :root { color-scheme: dark light; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang TC", "Microsoft JhengHei", sans-serif;
    margin: 0;
    padding: 32px 20px;
    background: #13111c;
    color: #f3f1f9;
    line-height: 1.75;
  }
  main {
    max-width: 760px;
    margin: 0 auto;
    background: #1e1a2d;
    border: 1px solid rgba(255,255,255,0.12);
    border-radius: 16px;
    padding: 28px 30px;
  }
  h1 { margin-top: 0; font-size: 1.65rem; color: #ff8fb1; }
  h2 { margin-top: 1.5rem; font-size: 1.15rem; color: #c4b5fd; }
  a { color: #93c5fd; }
  .nav { margin-top: 24px; padding-top: 16px; border-top: 1px solid rgba(255,255,255,0.12); display: flex; gap: 16px; flex-wrap: wrap; font-size: 0.92rem; }
</style>
""".strip()


def _wrap_html(title: str, body_html: str) -> str:
    return (
        "<!DOCTYPE html>"
        '<html lang="zh-Hant">'
        "<head>"
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        f"<title>{title}</title>"
        f"{BASE_STYLE}"
        "</head>"
        "<body>"
        "<main>"
        f"{body_html}"
        '<div class="nav">'
        '<a href="/">應用程式首頁 Home</a>'
        '<a href="/privacy">隱私權政策 Privacy Policy</a>'
        '<a href="/terms">服務條款 Terms of Service</a>'
        "</div>"
        "</main>"
        "</body>"
        "</html>"
    )


def render_home_page() -> str:
    """純函式：產生應用程式公開首頁（供瀏覽器與 Google OAuth 驗證檢視）。"""
    body = f"""
    <h1>{APP_DISPLAY_TITLE}</h1>
    <p><strong>Account-book（英雄記帳）</strong> 是一款支援多帳戶資產追蹤、信用卡電子帳單智能對帳、台美股投資組合估算與手機自動記帳的個人財務管理應用程式。</p>
    <h2>核心功能</h2>
    <ul>
      <li>Google OAuth 2.0 安全登入與個人帳本完全隔離</li>
      <li>日常收支、銀行活存與信用卡扣款帳戶管理</li>
      <li>AI 收據與信用卡帳單逐筆明細比對</li>
      <li>iOS 捷徑自動化消費通知即時入帳（個人專屬 Webhook Token 驗證）</li>
    </ul>
    <h2>聯絡開發者</h2>
    <p>如有帳號、隱私或使用問題，請聯繫：<a href="mailto:{CONTACT_EMAIL}">{CONTACT_EMAIL}</a></p>
    """
    return _wrap_html(APP_DISPLAY_TITLE, body)


def render_privacy_page() -> str:
    """純函式：產生應用程式隱私權政策頁面（供 Google OAuth 同意畫面使用）。"""
    body = f"""
    <h1>隱私權政策 (Privacy Policy)</h1>
    <p>本政策說明 <strong>{APP_DISPLAY_TITLE}</strong> 如何收集、使用與保護您的個人資料。</p>
    <h2>1. Google 帳號登入資料存取範圍</h2>
    <p>本應用程式僅向 Google OAuth 請求最基本的公開身分識別權限（<code>openid</code>、<code>email</code> 與 <code>profile</code>），用以識別您的登入身分、顯示名稱與電子郵件，並於伺服器為您建立彼此獨立隔離的個人帳本。本應用程式<strong>不會</strong>透過 Google OAuth 存取您的 Gmail 信件內容、Google 雲端硬碟或聯絡人。</p>
    <h2>2. 帳務與選填整合設定之儲存</h2>
    <ul>
      <li>您於 App 中輸入之帳戶餘額、收支流水、信用卡帳單與投資紀錄均以您的帳號 <code>user_id</code> 嚴格隔離儲存，其他使用者無法查詢或存取。</li>
      <li>若您自行選填個人 Gemini API Key、IMAP 收信應用程式密碼或帳單解密密碼，該設定僅綁定您本人帳號並僅供執行您本人授權之 AI 辨識與帳單同步功能，不會與他人共用或轉作他用。</li>
    </ul>
    <h2>3. 資料保護與刪除請求</h2>
    <p>系統採用 HTTPS 加密傳輸與簽章 JWT／個人 Webhook 金鑰驗證機制保護您的資料安全。若您希望查詢、匯出或刪除您的帳號及所有帳務紀錄，請來信至 <a href="mailto:{CONTACT_EMAIL}">{CONTACT_EMAIL}</a>，我們將於確認身分後為您處理。</p>
    """
    return _wrap_html(f"隱私權政策 - {APP_DISPLAY_TITLE}", body)


def render_terms_page() -> str:
    """純函式：產生應用程式服務條款頁面（供 Google OAuth 同意畫面使用）。"""
    body = f"""
    <h1>服務條款 (Terms of Service)</h1>
    <p>歡迎使用 <strong>{APP_DISPLAY_TITLE}</strong>。當您登入或使用本服務，即表示您同意以下條款：</p>
    <h2>1. 服務性質與使用規範</h2>
    <p>本應用程式提供個人日常記帳、信用卡帳單對帳、台美股報價試算與 AI 輔助財務整理功能。報價匯率、帳單辨識與 AI 建議僅供個人財務紀錄與參考，不構成投資顧問或法律、稅務意見。</p>
    <h2>2. 帳號與金鑰保管責任</h2>
    <p>請妥善保管您的 Google 帳號與設定頁所產生的個人專屬 iOS 捷徑 Webhook 金鑰，切勿公開分享給他人，以免未授權的資料寫入您的帳本。</p>
    <h2>3. 聯絡方式</h2>
    <p>若對本服務條款有任何疑問，請聯繫開發者：<a href="mailto:{CONTACT_EMAIL}">{CONTACT_EMAIL}</a></p>
    """
    return _wrap_html(f"服務條款 - {APP_DISPLAY_TITLE}", body)
