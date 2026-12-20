#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=Asia/Shanghai

# 参数处理
usage() {
    echo "Usage: ./rotate_reports.sh [--help]"
    echo "Archive reports and retain the latest 7 calendar days."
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

# 定位项目目录
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$ROOT/out"
HISTORY="$OUT/history"

# 计算七天保留期限
NOW="$(date '+%F %H-%M-%S')"
TODAY="${NOW%% *}"
TIME="${NOW#* }"
CUTOFF="$(date -d "$TODAY 6 days ago" +%F)"

# 检查四份报告
for file in summary.csv report.md real/summary.csv real/report.md; do
    [[ -f "$OUT/$file" && -r "$OUT/$file" ]] || {
        echo "[ERROR] Missing or unreadable report: $file" >&2
        exit 1
    }
done

# 每次运行独立归档
mkdir -p "$HISTORY/$TODAY"
ARCHIVE="$(mktemp -d "$HISTORY/$TODAY/$TIME.XXXXXX")"
mkdir -p "$ARCHIVE/real"

cp -p "$OUT/summary.csv" "$OUT/report.md" "$ARCHIVE/"
cp -p "$OUT/real/summary.csv" "$OUT/real/report.md" "$ARCHIVE/real/"

echo "[INFO] Archived: $ARCHIVE"

# 清理七天以前的历史目录
for dir in "$HISTORY"/*; do
    [[ -d "$dir" && ! -L "$dir" ]] || continue
    name="${dir##*/}"

    if [[ "$name" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ && "$name" < "$CUTOFF" ]]; then
        rm -rf -- "$dir"
        echo "[INFO] Removed: $name"
    fi
done

echo "[OK] Report rotation completed."
