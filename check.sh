#!/usr/bin/env bash
set -euo pipefail

log() {
    printf '[%s] CHECK: %s\n' "$(date +%T)" "$*"
}

LOG_FILE="./data/logs/access.log"

if [[ ! -f "$LOG_FILE" ]]; then
    log "告警：日志文件 $LOG_FILE 不存在"
    exit 1
fi

if [[ ! -r "$LOG_FILE" ]]; then
    log "告警：日志文件不可读"
    exit 1
fi

SIZE=$(stat -c "%s" "$LOG_FILE")
if [[ $SIZE -eq 0 ]]; then
    log "警告：日志文件为空"
else
    log "正常：日志存在，大小 ${SIZE} bytes"
fi
