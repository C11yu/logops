#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

BASE=$(pwd)
CHECK_FULL="${BASE}/check.sh"
ANALYZE_FULL="${BASE}/analyze.sh"

LINE_CHECK="*/5 * * * * bash ${CHECK_FULL}"
LINE_ANALYZE="0 0 * * * bash ${ANALYZE_FULL}"

current_cron=$(crontab -l 2>/dev/null)
need_modify=0

if ! echo "${current_cron}" | grep -Fq "${CHECK_FULL}";then
    current_cron+=$'\n'"${LINE_CHECK}"
    need_modify=1
fi

if ! echo "${current_cron}" | grep -Fq "${ANALYZE_FULL}";then
    current_cron+=$'\n'"${LINE_ANALYZE}"
    need_modify=1
fi

if [[ "${need_modify}" -eq 1 ]];then
    echo "${current_cron}" | crontab -
    echo "✅ cron定时任务已写入"
    crontab -l
else
    echo "ℹ️ cron任务已全部存在，无需重复添加"
fi

echo "安全卸载方式：执行 crontab -e 删除对应两行定时"
