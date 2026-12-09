#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
BASE=$(pwd)
OUT_DIR="${BASE}/out"
CHECK_FULL="${BASE}/check.sh"
ANALYZE_FULL="${BASE}/analyze.sh"

# 自动创建输出目录
mkdir -p "${OUT_DIR}"
CHECK_LOG="${OUT_DIR}/cron-check.log"
ANALYZE_LOG="${OUT_DIR}/cron-analyze.log"

# 带标记，方便卸载识别
LINE_CHECK="*/5 * * * * bash ${CHECK_FULL} >> ${CHECK_LOG} 2>&1 # LogOps check"
LINE_ANALYZE="0 0 * * * bash ${ANALYZE_FULL} >> ${ANALYZE_LOG} 2>&1 # LogOps analyze"

current_cron=$(crontab -l 2>/dev/null)
# 先清除所有旧的 LogOps 任务，实现幂等
current_cron=$(echo "${current_cron}" | grep -v '# LogOps check' | grep -v '# LogOps analyze')

# 追加两条新任务
current_cron+=$'\n'"${LINE_CHECK}"
current_cron+=$'\n'"${LINE_ANALYZE}"

echo "${current_cron}" | crontab -
echo "✅ cron 定时任务已更新完成"
crontab -l
echo "安全卸载方式：执行 ./uninstall_cron.sh"

