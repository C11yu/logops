#!/usr/bin/env bash
# 一键部署：环境检查 -> 配置校验 -> 构建 -> 拉起 -> 等健康
set -uo pipefail
cd "$(dirname "$0")" || exit 1

GREEN="\033[32m"; RED="\033[31m"; YEL="\033[33m"; N="\033[0m"
ok()  { printf "${GREEN}[ OK ]${N} %s\n" "$1"; }
bad() { printf "${RED}[FAIL]${N} %s\n" "$1"; }
warn(){ printf "${YEL}[WARN]${N} %s\n" "$1"; }

echo "===== LogOps 部署 ====="

command -v docker >/dev/null 2>&1 || { bad "docker 未安装"; exit 1; }
docker compose version >/dev/null 2>&1 || { bad "docker compose 不可用"; exit 1; }
ok "docker / compose 就绪"

if [ ! -f .env ]; then
    cp .env.sample .env
    warn "未找到 .env，已从 .env.sample 生成，请确认 HOST_UID/HOST_GID 与本机一致"
fi

set -a; . ./.env; set +a
WEB_PORT="${WEB_PORT:-8080}"
echo "外部端口 ${WEB_PORT} / 内部端口 ${WEB_INTERNAL_PORT:-8080} / UID:GID ${HOST_UID:-1000}:${HOST_GID:-1000}"

docker compose config >/dev/null 2>&1 && ok "compose 配置校验通过" || { bad "compose 配置有误，执行 docker compose config 查看"; exit 1; }

mkdir -p data/logs out
# 日志目录属主对齐，只用 chown + 常规权限，不用 777
if [ "$(stat -c '%u' data/logs 2>/dev/null || echo -1)" != "${HOST_UID:-1000}" ]; then
    sudo chown -R "${HOST_UID:-1000}:${HOST_GID:-1000}" data/logs 2>/dev/null \
        && ok "已修正 data/logs 属主" || warn "data/logs 属主修正需要 sudo，请手动执行"
fi
chmod 755 data/logs out 2>/dev/null || true

echo "--- 构建 ---"
docker compose build || { bad "构建失败"; exit 1; }
ok "镜像构建完成"

echo "--- 启动 ---"
docker compose up -d || { bad "启动失败"; exit 1; }

echo "--- 等待健康检查 ---"
for i in $(seq 1 30); do
    H=$(docker inspect logops-web --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' 2>/dev/null || echo none)
    [ "$H" = "healthy" ] && { ok "容器 healthy（${i}0% 内）"; break; }
    sleep 2
done

if [ "$H" != "healthy" ]; then
    bad "健康检查未通过，最近日志："
    docker compose logs --tail=50 web
    exit 1
fi

CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/" || echo 000)
[ "$CODE" = "200" ] && ok "首页 HTTP 200" || bad "首页 HTTP ${CODE}"

docker compose ps
echo ""
echo "访问地址：http://127.0.0.1:${WEB_PORT}/"
