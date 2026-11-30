#!/bin/sh
set -e

# 資料庫持久化自動初始化：若 Volume 目錄下尚無資料庫，複製初始資料庫以保留既有帳本紀錄
if [ ! -f /app/data/account_book.db ]; then
    if [ -f /app/seed_account_book.db ]; then
        echo "[Entrypoint] Initializing persistent database from seed..."
        cp /app/seed_account_book.db /app/data/account_book.db
        chmod 666 /app/data/account_book.db || true
    fi
fi

echo "[Entrypoint] Starting Uvicorn on 0.0.0.0:${PORT:-8080}..."
exec uvicorn app.main:app --host 0.0.0.0 --port "${PORT:-8080}"
