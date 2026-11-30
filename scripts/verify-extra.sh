#!/usr/bin/env bash
# 补充验证：镜像体积 / 挂载读写属性 / 环境变量注入 / 不同 UID / 内部端口同步
# 用法：bash scripts/verify-extra.sh
# 前置：logops-web:1.27 已构建，当前在仓库根目录

set -u
cd "$(dirname "$0")/.." || exit 1

IMG="logops-web:1.27"
MAIN="logops-web"
FAIL=0
pass() { printf '  [PASS] %s\n' "$1"; }
fail() { printf '  [FAIL] %s\n' "$1"; FAIL=$((FAIL+1)); }
info() { printf '  [INFO] %s\n' "$1"; }
sec()  { printf '\n===== %s =====\n' "$1"; }

cleanup() { docker rm -f uidtest porttest >/dev/null 2>&1 || true; }
cleanup
mkdir -p data/logs

# ---------------- 1 镜像体积 ----------------
sec "1 镜像体积（要求 < 300 MB）"
docker images "$IMG"
BYTES=$(docker image inspect "$IMG" --format '{{.Size}}')
MB=$(awk -v b="$BYTES" 'BEGIN{printf "%.1f", b/1024/1024}')
info "精确体积：${MB} MB（${BYTES} 字节）"
if awk -v m="$MB" 'BEGIN{exit !(m<300)}'; then pass "${MB} MB < 300 MB"; else fail "${MB} MB 超标"; fi

# ---------------- 2 挂载属性 ----------------
sec "2 挂载读写属性（inspect 口径）"
docker inspect "$MAIN" --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}  RW={{.RW}}{{"\n"}}{{end}}'

# 功能验证：日志目录可写
sec "3 日志目录可写验证"
if docker exec "$MAIN" sh -c 'echo "rw-probe $(date +%s)" >> /logs/nginx_access.log' 2>/dev/null; then
  LAST=$(tail -1 data/logs/nginx_access.log 2>/dev/null)
  info "宿主机读到末行：${LAST}"
  case "$LAST" in *rw-probe*) pass "容器写入 → 宿主机可读，挂载为可写";; *) fail "宿主未读到探测行";; esac
else
  fail "容器内无法写入 /logs"
fi

# 功能验证：配置目录只读
sec "4 配置目录只读验证"
if docker exec "$MAIN" sh -c 'touch /etc/nginx/conf.d/probe.txt' 2>/dev/null; then
  fail "conf 竟然可写，挂载模式不对"
else
  pass "写入 /etc/nginx/conf.d 被拒绝（Read-only file system）"
fi

# 功能验证：报表目录只读
sec "5 报表目录只读验证"
if docker exec "$MAIN" sh -c 'touch /usr/share/nginx/html/data/probe.txt' 2>/dev/null; then
  fail "out 竟然可写，挂载模式不对"
else
  pass "写入 /usr/share/nginx/html/data 被拒绝（Read-only file system）"
fi

# 宿主机侧状态
sec "6 宿主机日志文件"
ls -ln data/logs

# ---------------- 7 环境变量注入 ----------------
sec "7 环境变量注入验证"
info "容器 Config.User：$(docker inspect "$MAIN" --format '{{.Config.User}}')"
info "容器内 id：$(docker exec "$MAIN" id 2>/dev/null)"
info "容器内 WEB_INTERNAL_PORT=$(docker exec "$MAIN" printenv WEB_INTERNAL_PORT 2>/dev/null)"
docker inspect "$MAIN" --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -E 'WEB_INTERNAL_PORT|HOST_' || info "（HOST_UID/GID 以 Config.User 形式体现，不在 Env 里）"

CU=$(docker inspect "$MAIN" --format '{{.Config.User}}')
if [ -n "$CU" ] && [ "$CU" != "0" ] && [ "$CU" != "root" ]; then
  pass "运行身份由 HOST_UID:HOST_GID 注入 → ${CU}"
else
  fail "运行身份异常：${CU}"
fi

# ---------------- 8 不同 UID/GID 验证 ----------------
sec "8 不同 UID/GID（2000:2000）隔离验证"
rm -rf /tmp/uidtest && mkdir -p /tmp/uidtest/logs
chown 2000:2000 /tmp/uidtest/logs 2>/dev/null || sudo chown 2000:2000 /tmp/uidtest/logs
if docker run -d --name uidtest \
    --user 2000:2000 \
    -p 18090:8080 \
    -e WEB_INTERNAL_PORT=8080 \
    -v "$(pwd)/conf:/etc/nginx/conf.d:ro" \
    -v "$(pwd)/out:/usr/share/nginx/html/data:ro" \
    -v /tmp/uidtest/logs:/logs \
    "$IMG" >/dev/null; then
  sleep 4
  info "容器内 id：$(docker exec uidtest id 2>/dev/null)"
  CODE=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18090/health)
  [ "$CODE" = "200" ] && pass "UID 2000 下 /health 200" || fail "UID 2000 下 /health 返回 ${CODE}"
  info "日志属主：$(ls -ln /tmp/uidtest/logs | tail -n +2 | awk '{print $3":"$4}' | head -1)"
  docker exec uidtest sh -c 'echo uid2000 >> /logs/nginx_access.log' 2>/dev/null \
    && pass "UID 2000 可写日志目录" || fail "UID 2000 无法写日志目录"
else
  fail "UID 2000 容器启动失败"
fi
docker rm -f uidtest >/dev/null 2>&1

# ---------------- 9 内部端口同步验证 ----------------
sec "9 WEB_INTERNAL_PORT 变更同步验证（8080 → 18080）"
if docker run -d --name porttest \
    --user "$(id -u):$(id -g)" \
    -p 18081:18080 \
    -e WEB_INTERNAL_PORT=18080 \
    -v "$(pwd)/conf:/etc/nginx/conf.d:ro" \
    -v "$(pwd)/out:/usr/share/nginx/html/data:ro" \
    -v "$(pwd)/data/logs:/logs" \
    "$IMG" >/dev/null; then
  sleep 4
  info "Nginx 实际监听："
  docker exec porttest sh -c "nginx -T 2>/dev/null | grep -E '^\s*listen' | sort -u"
  info "端口映射："
  docker port porttest
  HEALTH=$(docker inspect --format '{{.State.Health.Status}}' porttest)
  info "健康状态：${HEALTH}"
  CODE=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18081/health)
  if [ "$CODE" = "200" ] && [ "$HEALTH" = "healthy" ]; then
    pass "监听 18080 / 映射 18081 / 健康检查 200 三者同步"
  else
    fail "端口同步异常：HTTP=${CODE} HEALTH=${HEALTH}"
    docker logs --tail 15 porttest 2>&1 | sed 's/^/    /'
  fi
  docker exec porttest sh -c "nginx -T 2>/dev/null | grep -c 'listen.*8080'" >/dev/null 2>&1
else
  fail "端口测试容器启动失败"
fi
docker rm -f porttest >/dev/null 2>&1

printf '\n===== 汇总 =====\n'
[ "$FAIL" -eq 0 ] && { echo "全部通过，截图归档"; exit 0; } || { echo "失败项：$FAIL"; exit 1; }
