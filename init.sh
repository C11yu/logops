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

ENV_FILE="./.env"
ENV_TPL="./.env.example"

# 初次生成 .env 模板
if [[ ! -f "${ENV_FILE}" ]]; then
    if [[ ! -f "${ENV_TPL}" ]]; then
        log "❌ 模板文件 .env.example 不存在"
        exit 1
    fi
    cp "${ENV_TPL}" "${ENV_FILE}"
    log "📄 已从 .env.example 生成 .env"
fi

# 补齐 .env.example 中缺失的变量
while IFS= read -r line; do
    [[ $line =~ ^# || -z $line ]] && continue
    key="${line%%=*}"
    if ! grep -E "^${key}=" "${ENV_FILE}" >/dev/null 2>&1; then
        echo "$line" >> "${ENV_FILE}"
        log "ℹ️ 补充公共变量 ${key}"
    fi
done < "${ENV_TPL}"


# 统一处理 APP_PASSWORD：空/缺失才生成，已有非空保留
if grep -E '^APP_PASSWORD=' "${ENV_FILE}" >/dev/null 2>&1; then
    pass_val=$(grep -E '^APP_PASSWORD=' "${ENV_FILE}" | cut -d'=' -f2)
    if [[ -z "${pass_val}" ]]; then
        RAND_PASS="$(head -c16 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
        sed -i "s/^APP_PASSWORD=.*/APP_PASSWORD=${RAND_PASS}/" "${ENV_FILE}"
        log "ℹ️ APP_PASSWORD 为空，已生成新密码"
    else
        log "✅ APP_PASSWORD 已存在且非空，保留原值"
    fi
else
    RAND_PASS="$(head -c16 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
    echo "APP_PASSWORD=${RAND_PASS}" >> "${ENV_FILE}"
    log "ℹ️ APP_PASSWORD 不存在，追加生成新密码"
fi

# 填充 HOST_UID / HOST_GID，禁止 UID=0
fill_uid_gid() {
    local my_uid
    my_uid="$(id -u)"
    local my_gid
    my_gid="$(id -g)"

    if grep -E '^HOST_UID=' "${ENV_FILE}" >/dev/null 2>&1; then
        local val_uid
        val_uid=$(grep -E '^HOST_UID=' "${ENV_FILE}" | cut -d'=' -f2)
        if ! [[ "${val_uid}" =~ ^[0-9]+$ ]]; then
            log "⚠️ HOST_UID 值【${val_uid}】不是合法数字，自动修正为 ${my_uid}"
            sed -i "s/^HOST_UID=.*/HOST_UID=${my_uid}/" "${ENV_FILE}"
        fi
    else
        echo "HOST_UID=${my_uid}" >> "${ENV_FILE}"
        val_uid="${my_uid}"
    fi

    # 核心校验：禁止 UID=0
    val_uid=$(grep -E '^HOST_UID=' "${ENV_FILE}" | cut -d'=' -f2)
    if [[ "${val_uid}" == "0" ]]; then
        log "❌ 不允许使用 UID=0（root）运行业务，请更换普通用户"
        exit 1
    fi

    if grep -E '^HOST_GID=' "${ENV_FILE}" >/dev/null 2>&1; then
        local val_gid
        val_gid=$(grep -E '^HOST_GID=' "${ENV_FILE}" | cut -d'=' -f2)
        if ! [[ "${val_gid}" =~ ^[0-9]+$ ]]; then
            log "⚠️ HOST_GID 值【${val_gid}】不是合法数字，自动修正为 ${my_gid}"
            sed -i "s/^HOST_GID=.*/HOST_GID=${my_gid}/" "${ENV_FILE}"
        fi
    else
        echo "HOST_GID=${my_gid}" >> "${ENV_FILE}"
    fi
}
fill_uid_gid

# WEB_INTERNAL_PORT 补全 + 合法性校验
fill_web_internal_port(){
    local PORT_DEFAULT="8080"
    local re_port='^[0-9]+$'
    if grep -E '^WEB_INTERNAL_PORT=' "${ENV_FILE}" >/dev/null 2>&1; then
        local port_val
        port_val=$(grep -E '^WEB_INTERNAL_PORT=' "${ENV_FILE}" | cut -d'=' -f2)
        if [[ "${port_val}" =~ ${re_port} && "${port_val}" -ge 1 && "${port_val}" -le 65535 ]]; then
            log "✅ WEB_INTERNAL_PORT 已有合法值 ${port_val}，保留不修改"
        else
            log "⚠️ WEB_INTERNAL_PORT【${port_val}】非法，修正为默认值 ${PORT_DEFAULT}"
            sed -i "s/^WEB_INTERNAL_PORT=.*/WEB_INTERNAL_PORT=${PORT_DEFAULT}/" "${ENV_FILE}"
        fi
    else
        log "ℹ️ WEB_INTERNAL_PORT 不存在，向 .env 补充默认值 ${PORT_DEFAULT}"
        echo "WEB_INTERNAL_PORT=${PORT_DEFAULT}" >> "${ENV_FILE}"
    fi
}
fill_web_internal_port

# 权限加固：.env 仅属主可读可写
chmod 600 "${ENV_FILE}"
log "🔒 .env 权限已设置为 600"

# 自动生成模拟日志
LOG_FILE="data/logs/access.log"
GEN_LOG_SCRIPT="./generate_logs.sh"
if [[ ! -s "${LOG_FILE}" ]]; then
    log "📄 日志不存在或为空，准备生成模拟日志"
    if [[ ! -f "${GEN_LOG_SCRIPT}" ]]; then
        log "❌ 缺少日志生成脚本：${GEN_LOG_SCRIPT}"
        exit 1
    fi
    if ! bash "${GEN_LOG_SCRIPT}"; then
        log "❌ generate_logs.sh 执行失败，日志生成中断"
        exit 1
    fi
    log "✅ 模拟日志生成完成"
else
    log "ℹ️ 已有非空日志，跳过生成"
fi

log "===== logops 环境初始化完成 ====="

