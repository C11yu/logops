#!/usr/bin/env bash

# 先切到脚本所在目录
cd "$(dirname "$0")"

# 日志输出
log_err() {
    printf '[%s] CHECK: %s\n' "$(date +%T)" "$*" >&2
}

# 依赖检查
need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        log_err "缺少依赖：$1，请先安装"
        exit 2
    fi
}

# 详细打印函数
verbose_print() {
    if [[ "${VERBOSE:-false}" == "true" ]]; then
        echo "$*"
    fi
}

# 帮助文档
show_help() {
cat <<EOF
用法：
    $0                 执行系统巡检（默认模式，仅异常输出）
    $0 --verbose       详细巡检模式，打印每一项检查数值与结果
    $0 --help          查看帮助

巡检项：磁盘使用率 | 内存使用率 | compose web 容器状态 | Web /health 健康接口
异常告警写入 out/alert.log；正常不输出告警文件

退出码：
    0 全部巡检正常
    1 巡检发现异常
    2 传入非法参数 / 配置错误
EOF
}

# ========== 参数解析 ==========
VERBOSE=false
if [[ $# -gt 0 ]]; then
    if [[ $# -eq 1 && "$1" == "--help" ]]; then
        show_help
        exit 0
    elif [[ $# -eq 1 && "$1" == "--verbose" ]]; then
        VERBOSE=true
    else
        log_err "参数错误"
        show_help
        exit 2
    fi
fi

# ========== 加载 .env ==========
if [[ ! -f ".env" ]]; then
    log_err "错误：缺少 .env，请先运行 ./init.sh"
    exit 2
fi
source .env

# 加载完成之后再开启严格模式
set -euo pipefail

# 校验数字百分比
check_num_percent() {
    local name="$1"
    local val="$2"
    if ! [[ "$val" =~ ^[0-9]+$ ]] || (( val < 1 || val > 100 )); then
        log_err "错误：${name} 不是合法百分比 (1~100)"
        exit 2
    fi
}

# 校验端口
check_port() {
    local val="$1"
    if ! [[ "$val" =~ ^[0-9]+$ ]] || (( val < 1 || val > 65535 )); then
        log_err "错误：WEB_PORT 不是合法端口"
        exit 2
    fi
}

# 必填变量校验
if [[ -z "${WEB_PORT:-}" ]]; then
    log_err "错误：WEB_PORT variable is not set"
    exit 2
fi
if [[ -z "${DISK_THRESHOLD:-}" ]]; then
    log_err "错误：DISK_THRESHOLD variable is not set"
    exit 2
fi
if [[ -z "${MEM_THRESHOLD:-}" ]]; then
    log_err "错误：MEM_THRESHOLD variable is not set"
    exit 2
fi

# 合法性校验
check_num_percent "DISK_THRESHOLD" "${DISK_THRESHOLD}"
check_num_percent "MEM_THRESHOLD" "${MEM_THRESHOLD}"
check_port "${WEB_PORT}"

# 依赖校验
need curl
need docker
need awk

ALERT_FILE="./out/alert.log"
RET_CODE=0

# 保证 out 目录存在
mkdir -p ./out

# 1. 磁盘使用率（根分区 /）
disk_usage=$(df -P / | awk 'NR==2 {gsub(/%/,"",$5);print $5}')
if (( disk_usage > DISK_THRESHOLD )); then
    msg="磁盘告警：当前 ${disk_usage}%，阈值 ${DISK_THRESHOLD}%"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
    verbose_print "[磁盘] 使用率：${disk_usage}%，阈值：${DISK_THRESHOLD}% 【异常】"
else
    verbose_print "[磁盘] 使用率：${disk_usage}%，阈值：${DISK_THRESHOLD}% 【正常】"
fi

# 2. 内存使用率
mem_total=$(free -b | awk '/^Mem:/ {print $2}')
mem_avail=$(free -b | awk '/^Mem:/ {print $7}')
mem_usage=$(( (mem_total - mem_avail) * 100 / mem_total ))
if (( mem_usage > MEM_THRESHOLD )); then
    msg="内存告警：当前 ${mem_usage}%，阈值 ${MEM_THRESHOLD}%"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
    verbose_print "[内存] 使用率：${mem_usage}%，阈值：${MEM_THRESHOLD}% 【异常】"
else
    verbose_print "[内存] 使用率：${mem_usage}%，阈值：${MEM_THRESHOLD}% 【正常】"
fi

# 3. compose web 服务状态检查
web_running=""
# 局部关闭 set -e，避免 docker compose 失败直接终止脚本
set +e
web_running=$(docker compose ps --format "{{.Service}}|{{.State}}" --no-trunc 2>/dev/null | awk -F'|' '$1=="web" {print $2; exit}')
compose_rc=$?
set -e

if [[ $compose_rc -ne 0 ]]; then
    msg="容器告警：docker compose 执行失败（Docker 未启动 / compose 不存在）"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
    verbose_print "[容器] docker compose 命令执行失败 【异常】"
elif [[ "${web_running}" != "running" ]]; then
    msg="容器告警：web 服务不在 running 状态"
    log_err "${msg}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] ${msg}" >> "${ALERT_FILE}"
    RET_CODE=1
    verbose_print "[容器] web 状态：${web_running:-未找到}，预期：running 【异常】"
else
    verbose_print "[容器] web 状态：${web_running}，预期：running 【正常】"
fi

# 4. /health 健康接口，增加超时
http_code=0
if ! http_code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 3 "http://127.0.0.1:${WEB_PORT}/health"); then
    log_err "告警：/health 接口无法连接"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] /health 接口无法连接" >> "${ALERT_FILE}"
    RET_CODE=1
    verbose_print "[健康接口] 连接失败，预期返回 200 【异常】"
elif [[ "${http_code}" != "200" ]]; then
    log_err "告警：/health 返回码 ${http_code}"
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] /health 返回码 ${http_code}" >> "${ALERT_FILE}"
    RET_CODE=1
    verbose_print "[健康接口] 返回码：${http_code}，预期：200 【异常】"
else
    verbose_print "[健康接口] 返回码：${http_code}，预期：200 【正常】"
fi

if [[ "${RET_CODE}" -eq 1 ]]; then
    exit 1
fi
exit 0

