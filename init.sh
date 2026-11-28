#!/usr/bin/env bash
set -euo pipefail

# 兼容写法，同时适配脚本文件执行
if [[ "${BASH_SOURCE[0]-}" != "" ]]; then
  SCRIPT_PATH="${BASH_SOURCE[0]}"
else
  SCRIPT_PATH="$0"
fi
PROJ_ROOT="$(cd "$(dirname -- "${SCRIPT_PATH}")" && pwd)"
cd "${PROJ_ROOT}" || exit 1

log() {
    printf '[%s] %s\n' "$(date +%T)" "$*"
}

need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        log "❌ 缺少依赖: $1，请先完成安装"
        exit 1
    fi
}

log "===== logops 环境初始化开始 ====="
for cmd in bash docker awk sed grep; do
    need "${cmd}"
done

if ! docker compose version >/dev/null 2>&1; then
    log "❌ 缺少 docker compose，请安装 Compose v2"
    exit 1
fi

DIR_LIST=("data/logs" "out" "conf")
for dir in "${DIR_LIST[@]}"; do
    if [ ! -d "${dir}" ]; then
        log "📁 创建目录 ${dir}"
        mkdir -p "${dir}"
    fi
done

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
    RAND_PASS=$(head -c16 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')
    sed -i "s/^APP_PASSWORD=.*/APP_PASSWORD=${RAND_PASS}/" "${ENV_FILE}"
    log "📄 已从 .env.example 生成 .env，并写入随机应用密码"
fi

log "===== logops 环境初始化完成 ====="
