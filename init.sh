#!/usr/bin/env bash
set -euo pipefail

# 日志输出函数
log() {
    printf '[%s] %s\n' "$(date +%T)" "$*"
}

# 依赖检查函数
need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        log "❌ 缺少依赖：$1，请先完成安装"
        exit 1
    fi
}

# 帮助信息
show_help() {
cat <<EOF
用法：
    $0          执行 logops 环境初始化
    $0 --help   查看帮助信息
EOF
}

# 参数解析
if [[ $# -eq 0 ]]; then
    :
elif [[ $# -eq 1 && "$1" == "--help" ]]; then
    show_help
    exit 0
else
    log "❌ 错误：不支持传入的参数"
    show_help
    exit 2
fi

# 获取脚本所在项目根目录
if [[ "${BASH_SOURCE[0]-}" != "" ]]; then
    SCRIPT_PATH="${BASH_SOURCE[0]}"
else
    SCRIPT_PATH="$0"
fi
PROJ_ROOT="$(cd "$(dirname -- "${SCRIPT_PATH}")" &> /dev/null && pwd)"
cd "${PROJ_ROOT}" || exit 1

log "===== logops 环境初始化开始 ====="

# 检查基础命令依赖
for cmd in docker bash awk sed grep; do
    need "${cmd}"
done


# 检查 docker compose
if ! docker compose version >/dev/null 2>&1; then
    log "❌ 缺少 docker compose，请安装 Compose v2"
    exit 1
fi

# 创建所需目录
DIR_LIST=("data/logs" "out" "conf")
for dir in "${DIR_LIST[@]}"; do
    if [ ! -d "${dir}" ]; then
        log "📁 创建目录 ${dir}"
        mkdir -p "${dir}"
    fi
done

# 生成 .env 配置文件（幂等，不覆盖已有文件）
ENV_FILE="./.env"
ENV_TPL="./.env.example"
if [[ -f "${ENV_FILE}" ]]; then
    log "✅ .env 文件已存在，跳过生成（不会覆盖原有配置）"
else
    if [[ ! -f "${ENV_TPL}" ]]; then
        log "❌ 模板文件 .env.example 不存在"
        exit 1
    fi
    cp "${ENV_TPL}" "${ENV_FILE}"
    RAND_PASS="$(head -c16 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
    sed -i "s/^APP_PASSWORD=.*/APP_PASSWORD=${RAND_PASS}/" "${ENV_FILE}"
    log "📄 已从 .env.example 生成 .env，并写入随机应用密码"
fi

# 自动生成10w模拟日志
LOG_FILE="data/logs/access.log"
GEN_LOG_SCRIPT="./generate_logs.sh"

# ! -s：文件不存在 或者 文件大小为0
if [[ ! -s "${LOG_FILE}" ]]; then
    log "📄 日志不存在或为空，准备生成模拟日志"
    if [[ ! -f "${GEN_LOG_SCRIPT}" ]]; then
        log "❌ 缺少日志生成脚本：${GEN_LOG_SCRIPT}"
        exit 1
    fi
    bash "${GEN_LOG_SCRIPT}"
    if [[ $? -ne 0 ]]; then
        log "❌ 执行 generate_logs.sh 生成日志失败"
        exit 1
    fi
    log "✅ 模拟日志生成完成"
else
    log "ℹ️ 已有非空日志，跳过生成"
fi

# HOST_UID / HOST_GID 日志目录权限适配
if [[ -f .env ]]; then
    set -a
    source .env
    set +a
fi

HOST_UID="${HOST_UID:-}"
HOST_GID="${HOST_GID:-}"

if [[ -z "${HOST_UID}" || -z "${HOST_GID}" ]]; then
    log "⚠️ HOST_UID / HOST_GID 未配置，跳过日志目录权限设置"
else
    if ! [[ "$HOST_UID" =~ ^[0-9]+$ ]] || ! [[ "$HOST_GID" =~ ^[0-9]+$ ]]; then
        log "❌ HOST_UID 或 HOST_GID 不是合法数字，终止权限配置"
        exit 1
    fi


    LOG_DIR="data/logs"
    log "ℹ️ 设置日志目录属主 ${HOST_UID}:${HOST_GID}"
    if ! chown -R "${HOST_UID}:${HOST_GID}" "${LOG_DIR}"; then
        log "❌ chown ${LOG_DIR} 执行失败，请检查文件系统权限"
        exit 1
    fi

    LOG_FILE="data/logs/access.log"
    if [[ -f "${LOG_FILE}" ]]; then
        chown "${HOST_UID}:${HOST_GID}" "${LOG_FILE}"
    fi
fi

log "===== logops 环境初始化完成 ====="
