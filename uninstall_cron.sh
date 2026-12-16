#!/usr/bin/env bash
set -euo pipefail

# 读出并过滤，grep 没匹配到也继续
new_content=$((crontab -l 2>/dev/null || true) \
  | grep -v '# LogOps check' \
  | grep -v '# LogOps analyze' \
  | grep -v '# LogOps rotate-container' \
  || true)
# 剔除空行
new_content=$(echo "$new_content" | sed '/^[[:space:]]*$/d')

# 这里直接输出，空的情况下 crontab - 就会清空
echo "$new_content" | crontab -
echo "✅ LogOps 相关 cron 任务已移除"
crontab -l

