#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
BASE=$(pwd)
OUT_DIR="${BASE}/out"

CHECK_FULL="${BASE}/check.sh"
ANALYZE_FULL="${BASE}/analyze.sh"
ROTATE_BIZ_FULL="${BASE}/rotate_biz_logs.sh"
ROTATE_FULL="${BASE}/rotate_reports.sh"

CHECK_LOG="${OUT_DIR}/cron-check.log"
ANALYZE_LOG="${OUT_DIR}/cron-analyze.log"
ROTATE_BIZ_LOG="${OUT_DIR}/cron-rotate-biz.log"

CRON_MARK_BEGIN="# >>> LogOps cron begin"
CRON_MARK_END="# <<< LogOps cron end"

usage() {
    echo "Usage: ./install_cron.sh [--help]"
    echo "Install LogOps cron jobs for the current user."
}

# 必须在读取、修改 crontab 之前处理帮助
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

CRONTAB_INPUT="$(mktemp)"
TMP_CRONTAB="$(mktemp)"
trap 'rm -f "${CRONTAB_INPUT}" "${TMP_CRONTAB}" "${TMP_CRONTAB}.new"' EXIT

# 读取现有 crontab。
# 返回码：
# 0  = 读取成功
# 10 = 当前没有 crontab
# 1  = 读取异常，必须停止，不能覆盖现有任务
read_existing_crontab() {
    local tmp_file
    local err_file
    local rc=0

    tmp_file="$(mktemp)"
    err_file="$(mktemp)"

    crontab -l >"$tmp_file" 2>"$err_file"
    rc=$?

    if [[ "$rc" -eq 0 ]]; then
        cp "$tmp_file" "$CRONTAB_INPUT"
        rm -f "$tmp_file" "$err_file"
        return 0
    fi

    local err_text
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
# 只要无法确认块边界，就停止写入，避免误删其他定时任务。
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
                echo "[ERROR] 第 ${line_no} 行出现重复的 LogOps 开始标记，缺少对应结束标记。" >&2
                return 1
            fi

            in_block=1
            continue
        fi

        if [[ "$line" == "$CRON_MARK_END" ]]; then
            end_count=$((end_count + 1))

            if [[ "$in_block" -eq 0 ]]; then
                echo "[ERROR] 第 ${line_no} 行出现孤立的 LogOps 结束标记，缺少对应开始标记。" >&2
                return 1
            fi

            in_block=0
            continue
        fi
    done <"$file"

    if [[ "$in_block" -eq 1 ]]; then
        echo "[ERROR] LogOps 开始标记缺少对应结束标记，已停止写入，未修改现有任务。" >&2
        return 1
    fi

    if [[ "$begin_count" -ne "$end_count" ]]; then
        echo "[ERROR] LogOps 标记数量不完整：开始标记 ${begin_count} 个，结束标记 ${end_count} 个。" >&2
        return 1
    fi

    return 0
}

# 分析和归档任务。
LINE_CHECK="*/5 * * * * bash \"${CHECK_FULL}\" >> \"${CHECK_LOG}\" 2>&1"

LINE_ANALYZE="0 0 * * * (cd \"${BASE}\" && bash \"${ANALYZE_FULL}\" --log data/logs/access.log --out out && bash \"${ANALYZE_FULL}\" --log data/logs/nginx_access.log --out out/real && bash \"${ROTATE_FULL}\") >> \"${ANALYZE_LOG}\" 2>&1 # LogOps analyze"

LINE_ROTATE_BIZ="0 0 * * * bash \"${ROTATE_BIZ_FULL}\" >> \"${ROTATE_BIZ_LOG}\" 2>&1"

CRON_BLOCK="${CRON_MARK_BEGIN}
${LINE_CHECK}
${LINE_ANALYZE}
${LINE_ROTATE_BIZ}
${CRON_MARK_END}"

TMP_CRONTAB="$(mktemp)"
set +e
READ_RC=0
read_existing_crontab
READ_RC=$?
set -e

if [[ "$READ_RC" -eq 1 ]]; then
    exit 2
fi

if [[ "$READ_RC" -eq 10 ]]; then
    : >"${CRONTAB_INPUT}"
fi

if [[ "$READ_RC" -eq 0 ]]; then
    if ! validate_cron_markers "${CRONTAB_INPUT}"; then
        exit 2
    fi
fi

if [[ -s "${CRONTAB_INPUT}" ]]; then
    cp "${CRONTAB_INPUT}" "${TMP_CRONTAB}"

    # 删除旧的 LogOps 标记块，同时兼容以前的单行标记。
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
fi

# 删除文件末尾多余空行。
sed -i -e :a -e '/^\n*$/{$d;N;ba' -e '}' "${TMP_CRONTAB}"

if [[ -s "${TMP_CRONTAB}" ]]; then
    printf '\n%s\n' "${CRON_BLOCK}" >>"${TMP_CRONTAB}"
else
    printf '%s\n' "${CRON_BLOCK}" >"${TMP_CRONTAB}"
fi

if ! crontab "${TMP_CRONTAB}"; then
    echo "[ERROR] 写入 crontab 失败，未完成安装。" >&2
    exit 2
fi

echo "✅ cron 定时任务已更新完成"
crontab -l
echo "安全卸载方式：执行 ./uninstall_cron.sh"

