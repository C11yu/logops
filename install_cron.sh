#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
BASE=$(pwd)
OUT_DIR="${BASE}/out"

CHECK_FULL="${BASE}/check.sh"
ANALYZE_FULL="${BASE}/analyze.sh"
ROTATE_CONTAINER_FULL="${BASE}/rotate_container_log.sh"

mkdir -p "${OUT_DIR}"

CHECK_LOG="${OUT_DIR}/cron-check.log"
ANALYZE_LOG="${OUT_DIR}/cron-analyze.log"
ROTATE_CONTAINER_LOG="${OUT_DIR}/cron-rotate-container.log"

LINE_CHECK="*/5 * * * * bash ${CHECK_FULL} >> ${CHECK_LOG} 2>&1 # LogOps check"
LINE_ANALYZE="0 0 * * * (cd \"${BASE}\" && bash \"${ANALYZE_FULL}\" --log data/logs/access.log --out out && bash \"${ANALYZE_FULL}\" --log data/logs/nginx.access.log --out out) >> ${ANALYZE_LOG} 2>&1 # LogOps analyze"
LINE_ROTATE_CONTAINER="0 0 * * * bash ${ROTATE_CONTAINER_FULL} >> ${ROTATE_CONTAINER_LOG} 2>&1 # LogOps rotate-container"

# 读取原有，过滤全部 LogOps 旧任务
current_cron=$( (crontab -l 2>/dev/null || true) \
  | grep -v '# LogOps check' \
  | grep -v '# LogOps analyze' \
  | grep -v '# LogOps rotate-container' \
  || true )

# 清理空行
current_cron=$(echo "$current_cron" | sed '/^[[:space:]]*$/d')

if [[ -n "$current_cron" ]]; then
  current_cron+=$'\n'"${LINE_CHECK}"$'\n'"${LINE_ANALYZE}"$'\n'"${LINE_ROTATE_CONTAINER}"
else
  current_cron="${LINE_CHECK}"$'\n'"${LINE_ANALYZE}"$'\n'"${LINE_ROTATE_CONTAINER}"
fi

echo "$current_cron" | crontab -
echo "✅ cron 定时任务已更新完成"
crontab -l
echo "安全卸载方式：执行 ./uninstall_cron.sh"

