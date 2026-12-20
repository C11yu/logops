#!/usr/bin/env bash
set -euo pipefail

PROJ_ROOT="$(cd "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null && pwd)"
CHECK_ABS="${PROJ_ROOT}/check.sh"
# 这里你自行替换成你的每日分析脚本绝对路径
ANALYZE_ABS="${PROJ_ROOT}/analyze.sh"
LOG_CHECK="${PROJ_ROOT}/out/cron-check.log"
LOG_ANALYZE="${PROJ_ROOT}/out/cron-analyze.log"

MARKER="# LogOps-task"

# 卸载函数
uninstall_logops_cron() {
    echo "移除 LogOps 自带 cron 任务，保留其他任务..."
    crontab -l 2>/dev/null | grep -v "${MARKER}" | crontab -
    echo "完成卸载"
}

# 帮助
show_help() {
cat <<EOF
用法：
    $0 install    安装/更新 cron 任务（幂等）
    $0 uninstall  移除 LogOps 的 cron 任务
EOF
}

if [[ $# -ne 1 ]]; then
    show_help
    exit 2
fi

if [[ "$1" == "uninstall" ]]; then
    uninstall_logops_cron
    exit 0
elif [[ "$1" != "install" ]]; then
    show_help
    exit 2
fi

# 确保目录存在
mkdir -p "${PROJ_ROOT}/out"

# 新任务：5分钟巡检 + 每日分析
new_jobs=(
"*/5 * * * * bash ${CHECK_ABS} >> ${LOG_CHECK} 2>&1 ${MARKER}"
"0 0 * * * bash ${ANALYZE_ABS} >> ${LOG_ANALYZE} 2>&1 ${MARKER}"
)

# 幂等：先过滤掉旧标记行，再追加新任务
old_cron=$(crontab -l 2>/dev/null || true)
filtered="$(echo "${old_cron}" | grep -v "${MARKER}")"
{
    echo "${filtered}"
    for j in "${new_jobs[@]}"; do
        echo "$j"
    done
} | crontab -

echo "✅ cron 任务已更新（幂等）"
echo "巡检日志：${LOG_CHECK}"
echo "每日分析日志：${LOG_ANALYZE}"
