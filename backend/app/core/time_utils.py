"""
統一台灣時間 (Asia/Taipei, UTC+8) 工具模組。
確保所有記帳交易、推播 Webhook、自動扣款與帳單核對之時間欄位皆以台灣本地時間儲存，
與 iOS 原生 App (`Asia/Taipei`) 顯示與傳送格式 100% 一致，消除 8 小時時差問題。
"""

from datetime import datetime, timedelta, timezone

TAIPEI_TZ = timezone(timedelta(hours=8))


def taipei_now() -> datetime:
    """回傳目前台灣時間 (UTC+8) 的 naive datetime，供資料庫 DateTime 欄位儲存。"""
    return datetime.now(TAIPEI_TZ).replace(tzinfo=None)


def to_taipei_naive(dt: datetime) -> datetime:
    """將帶時區之 datetime 轉為台灣時間 naive datetime；若原為 naive 則視為已是台灣時間原樣保留。"""
    if dt.tzinfo is None:
        return dt
    return dt.astimezone(TAIPEI_TZ).replace(tzinfo=None)
