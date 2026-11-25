#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
command -v docker >/dev/null 2>&1 || { echo "未安装 Docker"; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "未安装 Docker Compose v2"; exit 1; }
[ -f .env ] || cp .env.example .env
docker compose up -d --build
docker compose ps
PORT=$(grep -E '^NGINX_PORT=' .env | cut -d= -f2)
echo "启动完成，访问 http://localhost:${PORT:-8080}"
