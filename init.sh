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

# 参数解析（放在最前面！）
if [[ $# -gt 0 ]]; then
    case "$1" in
        --help)
            show_help
            exit 0
            ;;
        *)
            log "❌ 错误：不支持参数 '$1'"
            show_help
            exit 2
            ;;
    esac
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

log "===== logops 环境初始化完成 ====="

