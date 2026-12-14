#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
BASE=$(pwd)
OUT_DIR="${BASE}/out"
CHECK_FULL="${BASE}/check.sh"
ANALYZE_FULL="${BASE}/analyze.sh"

mkdir -p "${OUT_DIR}"
CHECK_LOG="${OUT_DIR}/cron-check.log"
ANALYZE_LOG="${OUT_DIR}/cron-analyze.log"

LINE_CHECK="*/5 * * * * bash ${CHECK_FULL} >> ${CHECK_LOG} 2>&1 # LogOps check"
LINE_ANALYZE="0 0 * * * bash ${ANALYZE_FULL} >> ${ANALYZE_LOG} 2>&1 # LogOps analyze"

# 读取原有，grep 无匹配也不炸
current_cron=$( (crontab -l 2>/dev/null || true) | grep -v '# LogOps check' | grep -v '# LogOps analyze' || true )
# 清理空行
current_cron=$(echo "$current_cron" | sed '/^[[:space:]]*$/d')

if [[ -n "$current_cron" ]]; then
    current_cron+=$'\n'"${LINE_CHECK}"$'\n'"${LINE_ANALYZE}"
else
    current_cron="${LINE_CHECK}"$'\n'"${LINE_ANALYZE}"
fi

echo "$current_cron" | crontab -
echo "✅ cron 定时任务已更新完成"
crontab -l
echo "安全卸载方式：执行 ./uninstall_cron.sh"

