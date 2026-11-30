FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
ENV TZ=Asia/Taipei

WORKDIR /app

# 安裝基本系統依賴
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    curl \
    ca-certificates \
    tzdata \
    && rm -rf /var/lib/apt/lists/*

# 安裝 Python 依賴
COPY backend/requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

# 複製應用程式後端與靜態前端資源
COPY backend/app /app/app
# 複製初始種子資料庫（若掛載之持久化磁碟尚無資料，啟動腳本將自動還原此種子檔）
COPY backend/account_book.db /app/seed_account_book.db

# 複製啟動腳本
COPY docker-entrypoint.sh /app/docker-entrypoint.sh
RUN sed -i 's/\r$//' /app/docker-entrypoint.sh && chmod +x /app/docker-entrypoint.sh

# 設定環境變數與持久化掛載目錄
ENV DATABASE_URL=sqlite:////app/data/account_book.db
ENV PORT=8080
RUN mkdir -p /app/data

EXPOSE 8080

ENTRYPOINT ["/app/docker-entrypoint.sh"]
