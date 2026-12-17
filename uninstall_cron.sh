#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
BASE=$(pwd)
OUT_DIR="${BASE}/out"

CRON_MARK_BEGIN="# >>> LogOps cron begin"
CRON_MARK_END="# <<< LogOps cron end"
UNINSTALL_LOG="${OUT_DIR}/cron-uninstall.log"

usage() {
    echo "Usage: ./uninstall_cron.sh [--help]"
    echo "Remove only LogOps cron jobs for the current user."
}

if [[ $# -gt 0 ]]; then
    if [[ "$1" == "--help" || "$1" == "-h" ]]; then
        usage
        exit 0
    fi

    echo "[ERROR] Invalid argument: $1" >&2
    usage >&2
    exit 2
fi

mkdir -p "${OUT_DIR}"

log() {
    printf "[%s] %s\n" "$(date '+%F %H-%M-%S')" "$*" | tee -a "${UNINSTALL_LOG}"
}

TMP_CRONTAB="$(mktemp)"
trap 'rm -f "${TMP_CRONTAB}"' EXIT

if ! crontab -l > "${TMP_CRONTAB}" 2>/dev/null; then
    log "[OK] No crontab found. Nothing to remove."
    exit 0
fi

awk -v begin="${CRON_MARK_BEGIN}" -v end="${CRON_MARK_END}" '
    $0 == begin { in_block = 1; next }
    $0 == end { in_block = 0; next }
    in_block { next }
    /# LogOps check/ { next }
    /# LogOps analyze/ { next }
    /# LogOps rotate-container/ { next }
    /# LogOps rotate-biz/ { next }
    { print }
' "${TMP_CRONTAB}" > "${TMP_CRONTAB}.new"

mv "${TMP_CRONTAB}.new" "${TMP_CRONTAB}"
crontab "${TMP_CRONTAB}"

log "[OK] LogOps cron jobs removed."

