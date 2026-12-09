#!/usr/bin/env bash
set -euo pipefail

current_cron=$(crontab -l 2>/dev/null)
current_cron=$(echo "${current_cron}" | grep -v '# LogOps check' | grep -v '# LogOps analyze')

echo "${current_cron}" | crontab -
echo "✅ 已移除 LogOps 定时任务，保留其他 cron 任务"
crontab -l
