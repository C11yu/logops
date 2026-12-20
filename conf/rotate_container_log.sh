#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=Asia/Shanghai

usage() {
    echo "Usage: ./rotate_container_log.sh [--help]"
    echo "Clean docker container json logs, retain latest 7 days logs. Need root privilege."
}

if (($#)); then
    if [[ $# -eq 1 && $1 == --help ]]; then
        usage
        exit 0
    fi
    echo "[ERROR] Invalid arguments" >&2
    usage >&2
    exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${ROOT}/../out"
LOG_FILE="${OUT}/rotate-container.log"

log() {
    printf "[%s] %s\n" "$(date '+%F %H-%M-%S')" "$*" | tee -a "${LOG_FILE}"
}

if [[ "${EUID}" -ne 0 ]]; then
    log "[ERROR] This script must run with root/sudo"
    exit 2
fi

DOCKER_CONTAINER_LOG="/var/lib/docker/containers"

log "==== Start clean container logs older than 7 days ===="

if [[ ! -d "${DOCKER_CONTAINER_LOG}" ]]; then
    log "[WARN] ${DOCKER_CONTAINER_LOG} does not exist. This is normal for Docker Desktop WSL."
    log "[WARN] The container logs are inside the Docker VM and not accessible in this WSL distro."
else
    find "${DOCKER_CONTAINER_LOG}" -name "*-json.log" -type f -mtime +7 -print || true
    find "${DOCKER_CONTAINER_LOG}" -name "*-json.log" -type f -mtime +7 -delete || true
fi

log "[OK] Container log rotation completed."
exit 0

