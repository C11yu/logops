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

CRONTAB_INPUT="$(mktemp)"
TMP_CRONTAB="$(mktemp)"
trap 'rm -f "${CRONTAB_INPUT}" "${TMP_CRONTAB}" "${TMP_CRONTAB}.new"' EXIT

# 返回码：
# 0  = 读取成功
# 10 = 当前没有 crontab
# 1  = 读取异常，必须停止，不能覆盖现有任务
read_existing_crontab() {
    local tmp_file
    local err_file
    local rc=0
    local err_text

    tmp_file="$(mktemp)"
    err_file="$(mktemp)"

    crontab -l >"$tmp_file" 2>"$err_file"
    rc=$?

    if [[ "$rc" -eq 0 ]]; then
        cp "$tmp_file" "$CRONTAB_INPUT"
        rm -f "$tmp_file" "$err_file"
        return 0
    fi

    err_text="$(cat "$err_file")"
    rm -f "$tmp_file" "$err_file"

    if [[ "$rc" -eq 1 && "$err_text" =~ 'no crontab for' ]]; then
          return 10
    fi

    echo "[ERROR] 读取 crontab 失败，已停止，未修改现有任务。" >&2
    echo "[ERROR] crontab 退出码: $rc" >&2
    echo "[ERROR] 错误信息: $err_text" >&2
    return 1
}

# 校验 LogOps 成对标记是否完整、顺序是否合法。
# 只要无法确认块边界，就停止卸载，避免误删其他定时任务。
validate_cron_markers() {
    local file="$1"
    local begin_count=0
    local end_count=0
    local in_block=0
    local line
    local line_no=0

    while IFS= read -r line || [[ -n "$line" ]]; do
        line_no=$((line_no + 1))

        if [[ "$line" == "$CRON_MARK_BEGIN" ]]; then
            begin_count=$((begin_count + 1))

            if [[ "$in_block" -eq 1 ]]; then
                log "[ERROR] 第 ${line_no} 行出现重复的 LogOps 开始标记，缺少对应结束标记。"
                return 1
            fi

            in_block=1
            continue
        fi

        if [[ "$line" == "$CRON_MARK_END" ]]; then
            end_count=$((end_count + 1))

            if [[ "$in_block" -eq 0 ]]; then
                log "[ERROR] 第 ${line_no} 行出现孤立的 LogOps 结束标记，缺少对应开始标记。"
                return 1
            fi

            in_block=0
            continue
        fi
    done <"$file"

    if [[ "$in_block" -eq 1 ]]; then
        log "[ERROR] LogOps 开始标记缺少对应结束标记，已停止卸载，未修改现有任务。"
        return 1
    fi

    if [[ "$begin_count" -ne "$end_count" ]]; then
        log "[ERROR] LogOps 标记数量不完整：开始标记 ${begin_count} 个，结束标记 ${end_count} 个。"
        return 1
    fi

    return 0
}


READ_RC=0
set +e
read_existing_crontab
READ_RC=$?
set -e

if [[ "$READ_RC" -eq 1 ]]; then
    log "[ERROR] 读取 crontab 失败，已停止，未修改现有任务。"
    exit 2
fi

if [[ "$READ_RC" -eq 10 ]]; then
    log "[OK] No crontab found. Nothing to remove."
    exit 0
fi

if ! validate_cron_markers "${CRONTAB_INPUT}"; then
    exit 2
fi

cp "${CRONTAB_INPUT}" "${TMP_CRONTAB}"

awk -v begin="${CRON_MARK_BEGIN}" -v end="${CRON_MARK_END}" '
    $0 == begin {
        in_block = 1
        next
    }

    $0 == end {
        in_block = 0
        next
    }

    in_block {
        next
    }

    /# LogOps check/ {
        next
    }

    /# LogOps analyze/ {
        next
    }

    /# LogOps rotate-container/ {
        next
    }

    /# LogOps rotate-biz/ {
        next
    }

    {
        print
    }
' "${TMP_CRONTAB}" >"${TMP_CRONTAB}.new"

mv "${TMP_CRONTAB}.new" "${TMP_CRONTAB}"

sed -i -e :a -e '/^\n*$/{$d;N;ba' -e '}' "${TMP_CRONTAB}"

if ! crontab "${TMP_CRONTAB}"; then
    log "[ERROR] 写入 crontab 失败，卸载未完成。"
    exit 2
fi

log "[OK] LogOps cron jobs removed."
