#!/usr/bin/env bash
# LogOps 模块 D —— 主验证脚本
# 用法：bash scripts/verify.sh        （在仓库根目录执行）
# 只做只读检查与一次隔离端口的临时容器，不改动已部署数据。
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1

PASS=0
FAIL=0
WARN=0
declare -a FAILED=()

C_OK="\033[32m"; C_NG="\033[31m"; C_WN="\033[33m"; C_IN="\033[36m"; C_0="\033[0m"

pass() { PASS=$((PASS+1)); printf "  [${C_OK}PASS${C_0}] %s\n" "$1"; }
fail() { FAIL=$((FAIL+1)); FAILED+=("$1"); printf "  [${C_NG}FAIL${C_0}] %s\n" "$1"; [ -n "${2:-}" ] && printf "         %s\n" "$2"; }
warn() { WARN=$((WARN+1)); printf "  [${C_WN}WARN${C_0}] %s\n" "$1"; }
info() { printf "  [${C_IN}INFO${C_0}] %s\n" "$1"; }
sec()  { printf "\n== %s ==\n" "$1"; }

TEST_PORT="${TEST_PORT:-18082}"
CNAME="logops-verify-$$"

cleanup() {
    docker rm -f "$CNAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# ---------------------------------------------------------------- 1
sec "1 环境与变量"
[ -f .env ] || { warn ".env 不存在，将使用默认值（建议 cp .env.sample .env）"; }
if [ -f .env ]; then
    # shellcheck disable=SC1091
    set -a; . ./.env; set +a
    info "读取变量文件：.env"
fi

WEB_PORT="${WEB_PORT:-8080}"
WEB_INTERNAL_PORT="${WEB_INTERNAL_PORT:-8080}"
HOST_UID="${HOST_UID:-$(id -u)}"
HOST_GID="${HOST_GID:-$(id -g)}"
info "WEB_PORT=${WEB_PORT} WEB_INTERNAL_PORT=${WEB_INTERNAL_PORT} UID:GID=${HOST_UID}:${HOST_GID}"

command -v docker >/dev/null 2>&1 && pass "docker 命令可用" || fail "docker 命令不可用"
docker compose version >/dev/null 2>&1 && pass "docker compose 可用（$(docker compose version --short 2>/dev/null)）" \
    || fail "docker compose 不可用"

# ---------------------------------------------------------------- 2
sec "2 Compose 配置解析"
if docker compose config >/tmp/logops-compose-config.$$ 2>/tmp/logops-compose-err.$$; then
    pass "docker compose config 解析通过"
    grep -q "container_name: logops-web" /tmp/logops-compose-config.$$ \
        && pass "服务/容器名正确（web / logops-web）" \
        || fail "容器名不是 logops-web"
    grep -q "max-size" /tmp/logops-compose-config.$$ \
        && pass "日志轮转配置存在（max-size / max-file）" \
        || fail "缺少日志轮转配置"
    grep -q "${WEB_INTERNAL_PORT}/health" /tmp/logops-compose-config.$$ \
        && pass "健康检查端口与 WEB_INTERNAL_PORT 同源" \
        || warn "健康检查里未读到 ${WEB_INTERNAL_PORT}/health，请人工确认"
else
    fail "docker compose config 解析失败" "$(tail -n 3 /tmp/logops-compose-err.$$ 2>/dev/null)"
fi
rm -f /tmp/logops-compose-config.$$ /tmp/logops-compose-err.$$

# ---------------------------------------------------------------- 3
sec "3 构建镜像"
if docker compose build >/tmp/logops-build.$$ 2>&1; then
    pass "docker build 成功"
else
    fail "docker build 失败" "$(tail -n 8 /tmp/logops-build.$$)"
fi

# ---------------------------------------------------------------- 4
sec "4 镜像体积（要求 < 300 MB）"
SIZE_BYTES=$(docker image inspect logops-web:1.27 --format '{{.Size}}' 2>/dev/null || echo 0)
SIZE_MB=$((SIZE_BYTES / 1024 / 1024))
if [ "$SIZE_MB" -gt 0 ] && [ "$SIZE_MB" -lt 300 ]; then
    pass "镜像体积 ${SIZE_MB} MB < 300 MB"
else
    fail "镜像体积异常：${SIZE_MB} MB"
fi

# ---------------------------------------------------------------- 5
sec "5 启动与健康状态"
docker compose up -d >/tmp/logops-up.$$ 2>&1 || fail "docker compose up 失败" "$(tail -n 6 /tmp/logops-up.$$)"
rm -f /tmp/logops-up.$$

HEALTH="none"
for _ in $(seq 1 30); do
    HEALTH=$(docker inspect logops-web --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' 2>/dev/null || echo none)
    [ "$HEALTH" = "healthy" ] && break
    sleep 2
done
[ "$HEALTH" = "healthy" ] && pass "容器进入 healthy" || fail "容器未进入 healthy（当前 ${HEALTH}）"

RUNNING=$(docker inspect logops-web --format '{{.State.Running}}' 2>/dev/null || echo false)
[ "$RUNNING" = "true" ] && pass "容器处于运行状态" || fail "容器未运行"

# ---------------------------------------------------------------- 6
sec "6 非 root 运行"
UID_IN=$(docker compose exec -T web id -u 2>/dev/null | tr -d '\r\n')
GID_IN=$(docker compose exec -T web id -g 2>/dev/null | tr -d '\r\n')
if [ -n "$UID_IN" ] && [ "$UID_IN" != "0" ]; then
    pass "容器内非 root：uid=${UID_IN} gid=${GID_IN}"
else
    fail "容器内是 root 或取不到身份" "uid=${UID_IN:-空}"
fi
[ "$UID_IN" = "$HOST_UID" ] && pass "容器 UID 与宿主机 HOST_UID 一致" \
    || warn "容器 UID=${UID_IN} 与 HOST_UID=${HOST_UID} 不一致（日志可能出现属主问题）"

CFG_USER=$(docker inspect logops-web --format '{{.Config.User}}' 2>/dev/null)
[ -n "$CFG_USER" ] && pass "Config.User=${CFG_USER}" || warn "Config.User 为空（依赖镜像内 USER）"

# ---------------------------------------------------------------- 7
sec "7 端口与首页"
HOME_CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/" || echo 000)
[ "$HOME_CODE" = "200" ] && pass "首页 HTTP ${HOME_CODE}" || fail "首页 HTTP ${HOME_CODE}"
HEALTH_CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/health" || echo 000)
[ "$HEALTH_CODE" = "200" ] && pass "/health HTTP ${HEALTH_CODE}" || fail "/health HTTP ${HEALTH_CODE}"

curl -s -m 5 "http://127.0.0.1:${WEB_PORT}/health" | grep -q "ok" \
    && pass "/health 响应体为 ok" || warn "/health 响应体不含 ok"

# ---------------------------------------------------------------- 8
sec "8 健康检查不污染访问日志"
curl -s -o /dev/null -m 5 "http://127.0.0.1:${WEB_PORT}/health" || true
sleep 1
HCOUNT=$(grep -c '"GET /health' data/logs/nginx_access.log 2>/dev/null || true)
HCOUNT=${HCOUNT:-0}
[ "$HCOUNT" -eq 0 ] && pass "/health 未写入访问日志（命中 0 条）" \
    || fail "访问日志中出现 ${HCOUNT} 条 /health 记录"

# ---------------------------------------------------------------- 9
sec "9 挂载路径与只读"
docker inspect logops-web --format '{{range .Mounts}}{{.Source}} -> {{.Destination}} {{if not .RW}}(ro){{else}}(rw){{end}}{{"\n"}}{{end}}' 2>/dev/null
docker compose exec -T web sh -c 'touch /etc/nginx/conf.d/__verify__ 2>/dev/null' \
    && fail "conf 目录可写（应为只读）" || pass "conf 只读挂载生效"
docker compose exec -T web sh -c 'touch /usr/share/nginx/html/data/__verify__ 2>/dev/null' \
    && fail "out 目录可写（应为只读）" || pass "out 只读挂载生效"

# ---------------------------------------------------------------- 10
sec "10 日志写入"
docker compose exec -T web sh -c 'test -w /logs' \
    && pass "/logs 可写" || fail "/logs 不可写"
BASE_LINES=$(wc -l < data/logs/nginx_access.log 2>/dev/null || echo 0)
for _ in 1 2 3; do curl -s -o /dev/null -m 5 "http://127.0.0.1:${WEB_PORT}/" || true; done
sleep 1
NEW_LINES=$(wc -l < data/logs/nginx_access.log 2>/dev/null || echo 0)
[ "$NEW_LINES" -gt "$BASE_LINES" ] && pass "访问日志持续写入（${BASE_LINES} → ${NEW_LINES} 行）" \
    || fail "访问日志未增长（${BASE_LINES} → ${NEW_LINES} 行）"

docker inspect logops-web --format '{{json .HostConfig.LogConfig}}' 2>/dev/null | grep -q 'max-size' \
    && pass "容器日志驱动已配置轮转" || warn "容器日志驱动未见 max-size"

# ---------------------------------------------------------------- 11
sec "11 重启后持久化"
B1=$(wc -l < data/logs/nginx_access.log 2>/dev/null || echo 0)
docker compose restart web >/dev/null 2>&1
for _ in $(seq 1 20); do
    H=$(docker inspect logops-web --format '{{.State.Health.Status}}' 2>/dev/null || echo none)
    [ "$H" = "healthy" ] && break
    sleep 2
done
B2=$(wc -l < data/logs/nginx_access.log 2>/dev/null || echo 0)
[ "$B2" -ge "$B1" ] && pass "重启后日志未被清空（${B1} → ${B2} 行）" \
    || fail "重启后日志丢失（${B1} → ${B2} 行）"
[ -f out/demo/summary.csv ] && pass "out/ 内容在重启后仍存在" || warn "out/demo/summary.csv 不存在"

# ---------------------------------------------------------------- 12
sec "12 非看板文件访问限制"
LOG_CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/nginx_access.log" || echo 000)
[ "$LOG_CODE" = "403" ] && pass "根目录下的 .log 被拒绝（403）" \
    || fail "日志类文件未被拦截（HTTP ${LOG_CODE}）"
DEMO_CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${WEB_PORT}/data/demo/summary.csv" || echo 000)
[ "$DEMO_CODE" = "200" ] && pass "统计 CSV 可正常读取（200）" \
    || warn "统计 CSV 返回 ${DEMO_CODE}，若尚未生成可忽略"

# ---------------------------------------------------------------- 13
sec "13 动态端口（隔离测试，不占用 ${WEB_PORT}）"
if docker run -d --name "$CNAME" \
        -e WEB_INTERNAL_PORT="$WEB_INTERNAL_PORT" \
        -v "$(pwd)/conf:/etc/nginx/conf.d:ro" \
        -p "${TEST_PORT}:${WEB_INTERNAL_PORT}" \
        logops-web:1.27 >/dev/null 2>&1; then
    sleep 4
    TP_CODE=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:${TEST_PORT}/health" || echo 000)
    [ "$TP_CODE" = "200" ] && pass "临时容器端口 ${TEST_PORT} 可用（与主容器 ${WEB_PORT} 不冲突）" \
        || fail "临时容器端口 ${TEST_PORT} 访问失败（HTTP ${TP_CODE}）"
    docker rm -f "$CNAME" >/dev/null 2>&1 || true
else
    fail "临时容器启动失败（可能 ${TEST_PORT} 被占用）" "$(docker run -d --name "${CNAME}-x" -p "${TEST_PORT}:80" logops-web:1.27 2>&1 | tail -n 2)"
    docker rm -f "${CNAME}-x" >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------- 汇总
printf "\n================ 汇总 ================\n"
printf "通过 %d 项，警告 %d 项，失败 %d 项\n" "$PASS" "$WARN" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
    printf "\n失败项：\n"
    for f in "${FAILED[@]}"; do printf "  - %s\n" "$f"; done
    exit 1
fi

printf "\n全部通过。访问地址：http://127.0.0.1:%s/\n" "$WEB_PORT"
exit 0