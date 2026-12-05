#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

show_help() {
cat <<EOF
用法：
    $0            执行系统巡检
    $0 --help     查看帮助

巡检项：磁盘使用率｜内存使用率｜compose web容器状态｜Web /health健康接口
异常告警写入 out/alert.log；正常不输出告警文件
退出码：
    0 全部巡检正常
    1 巡检发现异常
    2 传入非法参数
EOF
}

# 参数解析
if [[ $# -gt 0 ]]; then
    case "$1" in
        --help)
            show_help
            exit 0
            ;;
        *)
            echo "❌ 参数错误"
            exit 2
            ;;
    esac
fi

log_err(){
    printf '[%s] CHECK: %s\n' "$(date +%T)" "$*" >&2
}

ALERT_FILE="./out/alert.log"
RET_CODE=0

# 加载环境配置
if [[ ! -f ".env" ]]; then
    log_err "错误：缺少.env，请先运行 ./init.sh"
    exit 1
fi
# shellcheck source=.env
source .env

# 阈值兜底默认值
DISK_THRESHOLD=${DISK_THRESHOLD:-80}
MEM_THRESHOLD=${MEM_THRESHOLD:-90}
WEB_INTERNAL_PORT=${WEB_INTERNAL_PORT:-8080}

# ①磁盘使用率检查 /
disk_usage=$(df -P / | awk 'NR==2{gsub(/%/,"",$5);print $5}')
if [[ "${disk_usage}" -gt "${DISK_THRESHOLD}" ]];then
    msg="磁盘告警：当前${disk_usage}%，阈值${DISK_THRESHOLD}%"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
fi

# ②内存使用率检查
mem_usage=$(free | awk '/Mem:/{printf "%d", $3/$2*100}')
if [[ "${mem_usage}" -gt "${MEM_THRESHOLD}" ]];then
    msg="内存告警：当前${mem_usage}%，阈值${MEM_THRESHOLD}%"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
fi

# ③compose web容器运行状态检查
if ! docker compose ps --status running | grep -q "web";then
    msg="容器告警：web服务不在running状态"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
fi

# ④web /health健康接口检测
if ! curl -fs "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" >/dev/null 2>&1;then
    msg="接口告警：http://127.0.0.1:${WEB_INTERNAL_PORT}/health 访问失败"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
fi

exit ${RET_CODE}
