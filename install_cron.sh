#!/usr/bin/env bash
set -euo pipefail

SCRIPT_PATH="$(realpath check.sh)"
CRON_LINE="*/5 * * * * bash ${SCRIPT_PATH}"

if crontab -l 2>/dev/null | grep -Fq "$SCRIPT_PATH"; then
    echo "定时任务已存在，无需重复添加"
else
    (crontab -l 2>/dev/null; echo "$CRON_LINE") | crontab -
    echo "已添加定时任务：每 5 分钟执行一次 check.sh"
fi
