#!/usr/bin/env bash
# M3 测试脚本：一条命令跑完构建、体积、启动、访问、非 root、日志、端口变更
# 用法：bash scripts/verify.sh
# 前提：已装好 Docker 与 docker compose v2；脚本在仓库根目录执行

set -u
cd "$(dirname "$0")/.." || exit 1

IMAGE="logops-web:1.27"
CONTAINER="logops-verify"
NAME_ALT="logops-verify-alt"
FAIL=0

pass() { printf '  [PASS] %s\n' "$1"; }
fail() { printf '  [FAIL] %s\n' "$1"; FAIL=$((FAIL + 1)); }
info() { printf '  [INFO] %s\n' "$1"; }
section() { printf '\n== %s ==\n' "$1"; }

cleanup() {
  docker rm -f "$CONTAINER" "$NAME_ALT" >/dev/null 2>&1 || true
}

# 从 .env 或 .env.test 读变量；没有则用默认值
if [ -f .env ]; then ENVFILE=.env; elif [ -f .env.test ]; then ENVFILE=.env.test; else ENVFILE=""; fi
if [ -n "$ENVFILE" ]; then
  set -a
  # shellcheck disable=SC1090
  . "./$ENVFILE"
  set +a
  info "读取变量文件：$ENVFILE"
fi

WEB_PORT="${WEB_PORT:-8081}"
WEB_INTERNAL_PORT="${WEB_INTERNAL_PORT:-8080}"
HOST_UID="${HOST_UID:-$(id -u)}"
HOST_GID="${HOST_GID:-$(id -g)}"

info "WEB_PORT=${WEB_PORT} WEB_INTERNAL_PORT=${WEB_INTERNAL_PORT} UID:GID=${HOST_UID}:${HOST_GID}"

section "1 构建镜像"
if docker build -t "$IMAGE" . > /tmp/logops-build.log 2>&1; then
  pass "docker build 成功"
else
  fail "docker build 失败，日志见 /tmp/logops-build.log"
  tail -20 /tmp/logops-build.log
fi

section "2 镜像体积（要求 < 300 MB）"
SIZE_RAW=$(docker image inspect "$IMAGE" --format '{{.Size}}' 2>/dev/null || echo 0)
SIZE_MB=$(( SIZE_RAW / 1024 / 1024 ))
info "镜像体积：${SIZE_MB} MB"
if [ "$SIZE_MB" -gt 0 ] && [ "$SIZE_MB" -lt 300 ]; then
  pass "体积 ${SIZE_MB} MB < 300 MB"
else
  fail "体积不符合要求：${SIZE_MB} MB"
fi

section "3 启动容器（非 root 身份）"
cleanup
mkdir -p data/logs
if docker run -d --name "$CONTAINER" \
    --user "${HOST_UID}:${HOST_GID}" \
    -p "${TEST_PORT:-18082}:${WEB_INTERNAL_PORT}" \
    -e "WEB_INTERNAL_PORT=${WEB_INTERNAL_PORT}" \
    -e TZ=Asia/Shanghai \
    -v "$(pwd)/conf:/etc/nginx/conf.d:ro" \
    -v "$(pwd)/out:/usr/share/nginx/html/data:ro" \
    -v "$(pwd)/data/logs:/logs:rw" \
    "$IMAGE" > /dev/null; then
  pass "docker run 启动成功"
else
  fail "docker run 启动失败"
fi

section "4 等待健康状态（最多 40 秒）"
HEALTH="starting"
i=0
while [ "$i" -lt 40 ]; do
  HEALTH=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$CONTAINER" 2>/dev/null || echo none)
  [ "$HEALTH" = "healthy" ] && break
  sleep 1
  i=$((i + 1))
done
if [ "$HEALTH" = "healthy" ]; then
  pass "容器状态 healthy（Dockerfile HEALTHCHECK 生效）"
else
  fail "容器未进入 healthy，当前：${HEALTH}"
  docker logs --tail 20 "$CONTAINER" 2>&1 | sed 's/^/    /'
fi

section "5 首页与 /health 访问"
CODE_ROOT=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${TEST_PORT:-18082}/" 2>/dev/null)
[ "$CODE_ROOT" = "200" ] && pass "首页 HTTP 200" || fail "首页返回 ${CODE_ROOT:-连接失败}"

CODE_CSV=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${TEST_PORT:-18082}/data/summary.csv" 2>/dev/null)
if [ "$CODE_CSV" = "200" ]; then
  pass "/data/summary.csv HTTP 200"
elif [ "$CODE_CSV" = "404" ]; then
  info "/data/summary.csv 尚未生成（C 产出 out/summary.csv 后自动可用）"
else
  fail "/data/summary.csv 返回 ${CODE_CSV:-连接失败}"
fi

BODY=$(curl -s "http://127.0.0.1:${TEST_PORT:-18082}/health" 2>/dev/null)
CODE_HEALTH=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${TEST_PORT:-18082}/health" 2>/dev/null)
if [ "$CODE_HEALTH" = "200" ]; then
  pass "/health HTTP 200（响应体：${BODY}）"
else
  fail "/health 返回 ${CODE_HEALTH:-连接失败}"
fi

section "6 运行身份（必须非 root）"
IDENT=$(docker exec "$CONTAINER" id 2>/dev/null || echo "")
info "$IDENT"
if [ -n "$IDENT" ] && ! echo "$IDENT" | grep -q 'uid=0'; then
  pass "容器内非 root"
else
  fail "容器内是 root 或取不到身份"
fi

section "7 健康检查不污染访问日志"
if docker exec "$CONTAINER" sh -c 'grep -c "/health" /logs/nginx_access.log 2>/dev/null || echo 0' | grep -q '^0$'; then
  pass "nginx_access.log 中无 /health 记录"
else
  fail "访问日志中出现 /health 记录"
fi

section "8 访问日志写入"
LINES_BEFORE=$(wc -l < data/logs/nginx_access.log 2>/dev/null || echo 0)
for _ in 1 2 3 4 5; do curl -s -o /dev/null "http://127.0.0.1:${TEST_PORT:-18082}/" || true; done
sleep 1
LINES_AFTER=$(wc -l < data/logs/nginx_access.log 2>/dev/null || echo 0)
info "访问前后行数：${LINES_BEFORE} -> ${LINES_AFTER}"
if [ "$LINES_AFTER" -gt "$LINES_BEFORE" ]; then
  pass "宿主机 data/logs/nginx_access.log 新增记录"
else
  fail "访问日志未增加"
fi

if [ -f data/logs/access.log ]; then
  MOCK_BEFORE=$(md5sum data/logs/access.log | cut -d' ' -f1)
  info "模拟日志 access.log 存在，MD5=${MOCK_BEFORE}（方案要求保持不被容器修改）"
else
  info "模拟日志 access.log 尚未生成（可用 scripts/gen_mock_log.py 生成）"
fi

section "9 日志文件属主"
OWNER=$(stat -c '%u:%g' data/logs/nginx_access.log 2>/dev/null || echo "unknown")
info "nginx_access.log 属主：${OWNER}（期望 ${HOST_UID}:${HOST_GID}）"
if [ "$OWNER" = "${HOST_UID}:${HOST_GID}" ]; then
  pass "日志属主与运行身份一致"
else
  fail "日志属主不一致：${OWNER}"
fi

section "10 端口变量生效（改内部端口 + 宿主端口重启）"
cleanup
PORT2=18080
EXT2=18081
if docker run -d --name "$NAME_ALT" \
    --user "${HOST_UID}:${HOST_GID}" \
    -p "${EXT2}:${PORT2}" \
    -e "WEB_INTERNAL_PORT=${PORT2}" \
    -v "$(pwd)/conf:/etc/nginx/conf.d:ro" \
    -v "$(pwd)/out:/usr/share/nginx/html/data:ro" \
    -v "$(pwd)/data/logs:/logs:rw" \
    "$IMAGE" > /dev/null; then
  sleep 3
  CODE2=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${EXT2}/health" 2>/dev/null)
  if [ "$CODE2" = "200" ]; then
    pass "改端口后（内部 ${PORT2} / 宿主 ${EXT2}）健康检查 200"
  else
    fail "改端口后访问失败：${CODE2:-连接失败}"
    docker logs --tail 15 "$NAME_ALT" 2>&1 | sed 's/^/    /'
  fi
else
  fail "改端口后容器启动失败"
fi

section "11 容器退出行为"
cleanup
sleep 1
RUNNING=$(docker ps -q --filter "name=$CONTAINER" 2>/dev/null | wc -l)
[ "$RUNNING" -eq 0 ] && pass "docker rm -f 后容器已停止并清理" || fail "容器残留"

printf '\n== 汇总 ==\n'
if [ "$FAIL" -eq 0 ]; then
  printf '全部通过，截图保存本终端输出即可归档\n'
  exit 0
else
  printf '失败项：%d，请按上面 [FAIL] 逐条排查\n' "$FAIL"
  exit 1
fi
