#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=Asia/Shanghai

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${ROOT}/data/logs"
OUT_DIR="${ROOT}/out"
LOG_FILE="${OUT_DIR}/rotate-biz-log.log"
RETENTION_DAYS=7

DRY_RUN=0

usage() {
    echo "Usage: ./rotate_biz_logs.sh [--dry-run] [--help]"
    echo "Clean project business logs older than ${RETENTION_DAYS} natural days."
    echo "Only processes top-level *.log files in data/logs."
    echo "Current access, Nginx, error logs, .gitkeep and subdirectories are not deleted."
}

if [[ $# -gt 0 ]]; then
    case "$1" in
        --help|-h)
            usage
            exit 0
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        *)
            echo "[ERROR] Invalid argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
fi

if [[ $# -gt 0 ]]; then
    echo "[ERROR] Too many arguments" >&2
    usage >&2
    exit 2
fi

mkdir -p "${OUT_DIR}"

log() {
    printf "[%s] %s\n" "$(date '+%F %H-%M-%S')" "$*" | tee -a "${LOG_FILE}"
}

if [[ ! -d "${LOG_DIR}" ]]; then
    log "[ERROR] Log directory does not exist: ${LOG_DIR}"
    exit 2
fi

log "==== Start cleaning business logs older than ${RETENTION_DAYS} natural days ===="

# 严格按自然日零点判断。
# 例如今天是 2026-12-17，CUTOFF 为 2026-12-10 00:00:00。
CUTOFF="$(date -d "${RETENTION_DAYS} days ago" '+%F 00:00:00')"
log "[INFO] Cleanup cutoff: ${CUTOFF}"

# 使用临时文件承接 find 的输出，确保能够检查 find 的真实退出码。
# NUL 分隔用于兼容包含空格、换行等特殊字符的文件名。
FIND_TMP="$(mktemp)"
trap 'rm -f "${FIND_TMP}"' EXIT

set +e
find "${LOG_DIR}" \
    -maxdepth 1 \
    -type f \
    -name '*.log' \
    ! -name 'access.log' \
    ! -name 'nginx_access.log' \
    ! -name 'error.log' \
    ! -name '.gitkeep' \
    ! -newermt "${CUTOFF}" \
    -print0 >"${FIND_TMP}"

FIND_RC=$?
set -e

if [[ "${FIND_RC}" -ne 0 ]]; then
    log "[ERROR] Failed to scan log directory: ${LOG_DIR}"
    exit 3
fi

mapfile -d '' OLD_FILES <"${FIND_TMP}"


if [[ ${#OLD_FILES[@]} -eq 0 ]]; then
    log "[OK] No expired business log file found."
    exit 0
fi

FAILED_COUNT=0

for file in "${OLD_FILES[@]}"; do
    if [[ "${DRY_RUN}" -eq 1 ]]; then
        log "[DRY-RUN] Would delete: ${file}"
        continue
    fi

    if rm -- "${file}"; then
        log "[OK] Deleted: ${file}"
    else
        log "[ERROR] Delete failed: ${file}"
        FAILED_COUNT=$((FAILED_COUNT + 1))
    fi
done

if [[ "${DRY_RUN}" -eq 1 ]]; then
    log "[OK] Dry run completed. No file was deleted."
    exit 0
fi

if [[ "${FAILED_COUNT}" -gt 0 ]]; then
    log "[ERROR] Cleanup completed with ${FAILED_COUNT} failed file(s)."
    exit 1
fi

log "[OK] Business log cleanup completed."
exit 0

