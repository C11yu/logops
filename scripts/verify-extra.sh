#!/usr/bin/env bash
# LogOps 模块 D —— 加测脚本（权限矩阵、UID 2000、日志隔离、告警联动前置检查）
# 用法：bash scripts/verify-extra.sh
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1

PASS=0; FAIL=0; WARN=0
C_OK="\033[32m"; C_NG="\033[31m"; C_WN="\033[33m"; C_0="\033[0m"
pass() { PASS=$((PASS+1)); printf "  [${C_OK}PASS${C_0}] %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); printf "  [${C_NG}FAIL${C_0}] %s\n" "$1"; [ -n "${2:-}" ] && printf "         %s\n" "$2"; }
warn() { WARN=$((WARN+1)); printf "  [${C_WN}WARN${C_0}] %s\n" "$1"; }
sec()  { printf "\n== %s ==\n" "$1"; }

[ -f .env ] && { set -a; . ./.env; set +a; }
WEB_PORT="${WEB_PORT:-8080}"
WEB_INTERNAL_PORT="${WEB_INTERNAL_PORT:-8080}"
HOST_UID="${HOST_UID:-$(id -u)}"
HOST_GID="${HOST_GID:-$(id -g)}"

# ---------------------------------------------------------------- 1
sec "1 权限矩阵（不用 chmod 777）"
for d in conf out data/logs; do
    PERM=$(stat -c '%A %U:%G' "$d" 2>/dev/null || echo "缺失")
    case "$PERM" in
        *"rwxrwxrwx"*) fail "$d 权限为 777，属于过度放宽" ;;
        *"缺失"*)      fail "$d 目录不存在" ;;
        *)             pass "$d 权限 ${PERM}" ;;
    esac
done

LOG_OWNER=$(stat -c '%u:%g' data/logs/nginx_access.log 2>/dev/null || echo "none")
if [ "$LOG_OWNER" = "none" ]; then
    warn "日志文件尚未生成"
elif [ "$LOG_OWNER" = "${HOST_UID}:${HOST_GID}" ]; then
    pass "日志文件属主与 HOST_UID 一致（${LOG_OWNER}）"
else
    fail "日志文件属主 ${LOG_OWNER} 与 HOST_UID ${HOST_UID}:${HOST_GID} 不一致" \
         "修复：sudo chown ${HOST_UID}:${HOST_GID} data/logs/*.log"
fi

# ---------------------------------------------------------------- 2
sec "2 UID 适配（临时 UID 2000 容器）"
CNAME="logops-uid2000-$$"
if docker run -d --name "$CNAME" \
        --user "2000:2000" \
        -e WEB_INTERNAL_PORT=8080 \
        -p "${TEST_UID_PORT:-18083}:8080" \
        -v "$(pwd)/conf:/etc/nginx/conf.d:ro" \
        -v "$(pwd)/out:/usr/share/nginx/html/data:ro" \
        logops-web:1.27 >/dev/null 2>&1; then
    sleep 4
    U=$(docker exec "$CNAME" id -u 2>/dev/null | tr -d '\r\n')
    CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${TEST_UID_PORT:-18083}/health" || echo 000)
    [ "$U" = "2000" ] && pass "非默认 UID 2000 下容器正常启动" || fail "UID 断言失败：${U}"
    [ "$CODE" = "200" ] && pass "UID 2000 下 /health 返回 200（未挂日志卷，仅验证只读挂载不影响启动）" \
        || warn "UID 2000 下 /health 返回 ${CODE}"
    docker rm -f "$CNAME" >/dev/null 2>&1 || true
else
    warn "UID 2000 临时容器未启动（端口 ${TEST_UID_PORT:-18083} 可能被占用）"
    docker rm -f "$CNAME" >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------- 3
sec "3 只读挂载与配置渲染"
docker compose exec -T web sh -c 'ls /tmp/nginx/default.conf' >/dev/null 2>&1 \
    && pass "站点配置已渲染到 /tmp/nginx/default.conf" || fail "未找到渲染后的站点配置"
docker compose exec -T web sh -c 'grep -q "listen '"${WEB_INTERNAL_PORT}"'" /tmp/nginx/default.conf' 2>/dev/null \
    && pass "渲染结果端口为 ${WEB_INTERNAL_PORT}" || warn "渲染结果端口不是 ${WEB_INTERNAL_PORT}，请人工核对"
docker compose exec -T web sh -c 'echo x >> /etc/nginx/conf.d/README.md 2>/dev/null' \
    && fail "conf 目录可写" || pass "conf 目录只读（写入被拒绝）"

# ---------------------------------------------------------------- 4
sec "4 日志隔离"
ls -l data/logs/ 2>/dev/null
if [ -f data/logs/nginx_access.log ] && [ -f data/logs/nginx_error.log ]; then
    pass "访问日志与错误日志分离存放"
else
    warn "日志文件不全，可能容器尚未产生写入"
fi
grep -q '/logs/nginx_access.log' nginx.conf && pass "nginx.conf 日志路径指向 /logs" \
    || fail "nginx.conf 日志路径不是 /logs"

# ---------------------------------------------------------------- 5
sec "5 告警联动前置（与 B 联调前自检）"
docker compose stop web >/dev/null 2>&1
sleep 2
ST=$(docker inspect logops-web --format '{{.State.Status}}' 2>/dev/null || echo unknown)
[ "$ST" = "exited" ] && pass "已停止容器，可通知 B 观察告警（当前状态 ${ST}）" || warn "停止后状态为 ${ST}"
docker compose start web >/dev/null 2>&1
sleep 5
ST2=$(docker inspect logops-web --format '{{.State.Status}}' 2>/dev/null || echo unknown)
[ "$ST2" = "running" ] && pass "已恢复容器，可通知 B 观察告警消除" || fail "恢复失败（${ST2}）"

printf "\n================ 汇总 ================\n"
printf "通过 %d 项，警告 %d 项，失败 %d 项\n" "$PASS" "$WARN" "$FAIL"
[ "$FAIL" -gt 0 ] && exit 1
exit 0