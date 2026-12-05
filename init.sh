#!/usr/bin/env bash
set -euo pipefail

log() {
    printf '[%s] %s\n' "$(date +%T)" "$*"
}

need() {
    if ! command -v "$1" >/dev/null 2>&1; then
        log "❌ 缺少依赖：$1，请先安装"
        exit 1
    fi
}

show_help() {
cat <<EOF
用法：
    $0          执行 logops 环境初始化
    $0 --help   查看帮助
EOF
}

if [[ $# -eq 1 && "$1" == "--help" ]]; then
    show_help
    exit 0
elif [[ $# -gt 0 ]]; then
    log "❌ 参数错误"
    show_help
    exit 1
fi

need id
need grep

ENV_FILE=".env"
MY_UID="$(id -u)"
MY_GID="$(id -g)"

if [[ ! -f "$ENV_FILE" ]]; then
    log "📄 新建 .env 文件"
    cat > "$ENV_FILE" <<EOF
HOST_UID=${MY_UID}
HOST_GID=${MY_GID}
EOF
else
    if ! grep -q '^HOST_UID=' "$ENV_FILE"; then
        echo "HOST_UID=${MY_UID}" >> "$ENV_FILE"
    fi
    if ! grep -q '^HOST_GID=' "$ENV_FILE"; then
        echo "HOST_GID=${MY_GID}" >> "$ENV_FILE"
    fi
fi

log "✅ 读取 .env 配置"
source "$ENV_FILE"
re='^[0-9]+$'
if ! [[ $HOST_UID =~ $re ]]; then
    log "⚠️ HOST_UID 非法，自动修正为 ${MY_UID}"
    sed -i "s/^HOST_UID=.*/HOST_UID=${MY_UID}/" "$ENV_FILE"
fi
if ! [[ $HOST_GID =~ $re ]]; then
    log "⚠️ HOST_GID 非法，自动修正为 ${MY_GID}"
    sed -i "s/^HOST_GID=.*/HOST_GID=${MY_GID}/" "$ENV_FILE"
fi

if ! bash generate_logs.sh; then
    log "❌ generate_logs.sh 执行失败"
    exit 1
fi

log "🎉 init 初始化完成"
