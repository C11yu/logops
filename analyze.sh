#!/usr/bin/env bash

# LogOps - 日志分析工具
# Version: V1.1
# 功能：日志解析、六类指标统计及 CSV/Markdown 报告生成

set -euo pipefail

# 统一区域设置，保证数字格式和后续排序行为一致
export LC_ALL=C

# Module 01: Environment Initialization

# 自动定位项目根目录
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || {
    printf '[ERROR] Cannot locate project directory.\n' >&2
    exit 1
}

# 默认输入、输出及配置文件路径
LOG="$ROOT/data/logs/access.log"
OUT="$ROOT/out"
ENV_FILE="$ROOT/.env"

# TOP N 默认配置
DEFAULT_TOP=10
TOP=""
TOP_SOURCE=""
TOP_GIVEN=0

# Module 02: CLI Output

# 根据终端环境决定是否启用颜色
if [[ -t 1 && -z "${NO_COLOR+x}" ]]; then
    GREEN=$'\033[32m'
    GRAY=$'\033[90m'
    RESET=$'\033[0m'
else
    GREEN=""
    GRAY=""
    RESET=""
fi

# 标准运行信息
log_info() {
    printf '%s[INFO]%s %s\n' "$GRAY" "$RESET" "$*"
}

# 成功信息
log_success() {
    printf '%s[ OK ]%s %s\n' "$GREEN" "$RESET" "$*"
}

# 错误信息输出至标准错误
log_error() {
    if [[ -t 2 && -z "${NO_COLOR+x}" ]]; then
        printf '\033[31m[ERROR]\033[0m %s\n' "$*" >&2
    else
        printf '[ERROR] %s\n' "$*" >&2
    fi
}

# Module 03: Help & Error Handling

# 显示脚本帮助
usage() {
    cat <<'EOF'
LogOps / Access Log Analyzer

Usage:
  ./analyze.sh [OPTIONS]

Options:
  --log PATH    Input access log
  --top N       Number of top requested URLs
  --out DIR     Report output directory
  --help        Show this help message

Defaults:
  Log           data/logs/access.log
  Top N         TOP_N configuration, fallback to 10
  Output        out/

Relative paths are resolved from the project directory.

Exit codes:
  0             Success
  1             Runtime error
  2             Invalid arguments

EOF
}

# 处理运行错误
die() {
    log_error "$*"
    exit 1
}

# 处理参数错误
usage_error() {
    log_error "$*"
    printf '\n' >&2
    usage >&2
    exit 2
}

# 检查选项是否具有对应的参数值
require_value() {
    if (( $# < 2 )) ||
       [[ -z "${2-}" || "${2-}" == --* ]]; then
        usage_error "Missing value for $1."
    fi
}

# Module 04: Argument Parsing

# 逐个解析命令行参数
while (( $# > 0 )); do
    case "$1" in
        --log)
            require_value "$@"
            LOG="$2"
            shift 2
            ;;

        --top)
            require_value "$@"
            TOP="$2"
            TOP_SOURCE="Command line"
            TOP_GIVEN=1
            shift 2
            ;;

        --out)
            require_value "$@"
            OUT="$2"
            shift 2
            ;;

        --help)
            usage
            exit 0
            ;;

        *)
            usage_error "Unknown option: $1"
            ;;
    esac
done

# Module 05: Configuration Loading

# 只读取 .env 中的 TOP_N，不执行其中的内容
load_top_config() {
    local line

    if (( TOP_GIVEN == 1 )); then
        return 0
    fi

    # 优先读取运行环境变量
    if [[ -v TOP_N ]]; then
        TOP="$TOP_N"
        TOP_SOURCE="Environment"
        return 0
    fi

    # 读取项目配置文件
    if [[ -e "$ENV_FILE" ]]; then
        [[ -f "$ENV_FILE" && -r "$ENV_FILE" ]] ||
            die "Cannot read configuration file: $ENV_FILE"

        while IFS= read -r line || [[ -n "$line" ]]; do
            # 兼容 Windows CRLF 换行格式
            line="${line%$'\r'}"

            if [[ "$line" == TOP_N=* ]]; then
                TOP="${line#TOP_N=}"
                TOP_SOURCE=".env"
            fi
        done < "$ENV_FILE"
    fi

    # 配置不存在时使用默认值
    if [[ -z "$TOP_SOURCE" ]]; then
        TOP="$DEFAULT_TOP"
        TOP_SOURCE="Default"
    fi
}

load_top_config

# TOP N 必须为正整数，统一去除前导零
if [[ "$TOP" =~ ^0*([1-9][0-9]*)$ ]]; then
    TOP="${BASH_REMATCH[1]}"
else
    usage_error "TOP N must be a positive integer: $TOP"
fi

# Module 06: Path Resolution

# 将相对路径转换为基于项目根目录的路径
if [[ "$LOG" != /* ]]; then
    LOG="$ROOT/$LOG"
fi

if [[ "$OUT" != /* ]]; then
    OUT="$ROOT/$OUT"
fi

# Module 07: Dependency & Input Validation

# 检查后续分析需要的基础命令
for cmd in awk sort mkdir mktemp mv rm; do
    command -v "$cmd" >/dev/null 2>&1 ||
        die "Required command not found: $cmd"
done

# 检查日志文件是否存在
[[ -e "$LOG" ]] ||
    die "Log file not found: $LOG"

# 检查输入是否为普通文件
[[ -f "$LOG" ]] ||
    die "Input path is not a regular file: $LOG"

# 检查日志文件是否可读
[[ -r "$LOG" ]] ||
    die "Log file is not readable: $LOG"

# 创建报告输出目录
mkdir -p -- "$OUT" ||
    die "Cannot create output directory: $OUT"

# 检查输出目录权限
[[ -d "$OUT" && -w "$OUT" && -x "$OUT" ]] ||
    die "Output directory is not writable or accessible: $OUT"

# Module 08: Preflight Result

printf 'LogOps / Access Log Analyzer\n\n'

printf '  %-18s %s\n' 'Version' 'V1.1'
printf '  %-18s %s\n' 'Input log' "$LOG"
printf '  %-18s %s\n' 'Top N' "$TOP"
printf '  %-18s %s\n' 'Config source' "$TOP_SOURCE"
printf '  %-18s %s\n' 'Output directory' "$OUT"

printf '\n'

log_success 'Dependency check passed.'
log_success 'Input validation passed.'
log_success 'Output directory is ready.'

if [[ ! -s "$LOG" ]]; then
    log_info 'Input log is empty.'
fi

printf '\n'


# Module 09: Temporary Workspace

WORK="$(mktemp -d)" ||
    die 'Cannot create temporary workspace.'

trap 'rm -rf -- "$WORK"' EXIT

: > "$WORK/errors.log" ||
    die 'Cannot initialize error detail file.'

log_info 'Analyzing access logs...'

# Module 10: Log Parsing & Metrics Aggregation

: > "$WORK/date-hour.tsv" || die 'Cannot initialize date-hour data.'
export LOGOPS_DATE_HOURS="$WORK/date-hour.tsv"

if ! awk -v error_file="$WORK/errors.log" '

# 解析 Nginx Combined 格式

# 按公历计算每月天数，兼容闰年
function logops_month_days(y,m) {
    if (m == 2)
        return 28 + ((y%4 == 0 && y%100 != 0) || y%400 == 0)
    return (m == 4 || m == 6 || m == 9 || m == 11) ? 30 : 31
}

# 北京时间可能跨日、跨月或跨年：保留日期偏移量
function logops_date_hour(y,m,d,shift,h) {
    d += shift
    while (d < 1) {
        if (--m < 1) { m = 12; y-- }
        d += logops_month_days(y,m)
    }
    while (d > logops_month_days(y,m)) {
        d -= logops_month_days(y,m)
        if (++m > 12) { m = 1; y++ }
    }
    if (y < 1 || y > 9999) return ""
    return sprintf("%04d-%02d-%02d %02d:00",y,m,d,h)
}

function parse_log(line,    p,meta,req,resp,dt,tz,offset,minutes,y,m,d,shift) {

    # 兼容 CRLF 换行格式
    sub(/\r$/, "", line)

    # 检查引号及字段边界
    if (split(line,p,"\"") != 7 || p[7] !~ /^[[:space:]]*$/ || p[5] !~ /^[[:space:]]+$/)
        return 0

    # 提取 IP 和时间字段
    if (split(p[1],meta," ") != 5 || meta[2] != "-")
        return 0

    # 提取请求方法、URL 和 HTTP 协议
    if (split(p[2],req," ") != 3 || req[3] !~ /^HTTP\/[0-9]+(\.[0-9]+)?$/)
        return 0

    # 检查状态码和响应大小
    if (split(p[3],resp," ") != 2 || resp[1] !~ /^[1-5][0-9][0-9]$/ || resp[2] !~ /^[0-9]+$/)
        return 0

    # 拆分日期时间
    if (meta[4] !~ /^\[/ || split(substr(meta[4],2),dt,/[\/:]/) != 6)
        return 0

    # 检查日期的基本格式和范围
    if (dt[1] !~ /^[0-9][0-9]$/ || dt[1]+0 < 1 || dt[1]+0 > 31)
        return 0

    if (dt[2] !~ /^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)$/)
        return 0

    if (dt[3] !~ /^[0-9][0-9][0-9][0-9]$/)
        return 0

    # 检查时分秒范围
    if (dt[4] !~ /^[0-9][0-9]$/ || dt[4]+0 > 23)
        return 0

    if (dt[5] !~ /^[0-9][0-9]$/ || dt[5]+0 > 59)
        return 0

    if (dt[6] !~ /^[0-9][0-9]$/ || dt[6]+0 > 59)
        return 0

    # 检查时区格式
    if (meta[5] !~ /^[+-][0-9][0-9][0-9][0-9]\]$/)
        return 0

    tz = meta[5]

    if (substr(tz,2,2)+0 > 23 || substr(tz,4,2)+0 > 59)
        return 0

    # 计算原始时区偏移量，保持表达式在同一行
    offset = substr(tz,2,2)*60 + substr(tz,4,2)

    if (substr(tz,1,1) == "-")
        offset = -offset

    # 转换为北京时间
    minutes = dt[4]*60 + dt[5] - offset + 480
    # 先保留日期偏移，再对分钟数取模
    shift = int((minutes - ((minutes % 1440) + 1440) % 1440)/1440)
    minutes = ((minutes % 1440) + 1440) % 1440
    y = dt[3]+0
    m = int((index("JanFebMarAprMayJunJulAugSepOctNovDec",dt[2])-1)/3)+1
    d = dt[1]+0
    if (y < 1 || d > logops_month_days(y,m)) return 0
    date_hour = logops_date_hour(y,m,d,shift,int(minutes/60))
    if (date_hour == "") return 0

    # 保存解析结果
    ip = meta[1]
    url = req[2]
    status = resp[1]+0
    hour = int(minutes/60)

    return 1
}

BEGIN {
    OFS = "\t"
    total = invalid = unique = 0
}

{
    # 异常记录不参与指标统计
    # 兼容 CRLF 和 Nginx Combined + rt=数字（原始日志文件不修改）
    sub(/\r$/, "", $0)
    sub(/[[:blank:]]+rt=[0-9]+([.][0-9]+)?[[:blank:]]*$/, "", $0)
    if (!parse_log($0)) {
        invalid++
        next
    }

    # 指标1：总请求数
    total++

    # 指标2：独立 IP 数
    if (!(ip in ips)) {
        ips[ip] = 1
        unique++
    }

    # 指标3：URL 访问次数
    urls[url]++

    # 指标4：HTTP 状态码分布
    statuses[status]++

    # 指标5：5xx错误统计
    if (status >= 500 && status <= 599) {
        errors[status]++
        print $0 > error_file
    }

    # 指标6：北京时间请求趋势
    hourly[hour]++
    date_hours[date_hour]++
    dates[substr(date_hour,1,10)] = 1
}

END {
    # 内部辅助指标
    print "raw_lines","all",NR+0
    print "invalid_records","all",invalid+0

    # 总请求数与独立 IP
    print "total_requests","all",total+0
    print "unique_ips","all",unique+0

    # URL 访问次数
    for (u in urls)
        print "top_url",u,urls[u]

    # 状态码分布
    for (s=100;s<=599;s++)
        if (s in statuses)
            print "status_code",s,statuses[s]

    # 5xx错误分布
    for (s=500;s<=599;s++)
        if (s in errors)
            print "error_5xx",s,errors[s]

    # 输出完整24小时
    for (h=0;h<24;h++)
        print "hourly",sprintf("%02d",h),hourly[h]+0

    # 每个有有效请求的北京时间日期输出完整24小时
    for (d in dates)
        for (h=0;h<24;h++) {
            key = sprintf("%s %02d:00",d,h)
            print key,date_hours[key]+0 > ENVIRON["LOGOPS_DATE_HOURS"]
        }
}

' "$LOG" > "$WORK/raw.tsv"; then
    die 'Log parsing or aggregation failed.'
fi

# 时间序列独立排序，不加入 CSV 的六类指标
sort -t $'\t' -k1,1 "$WORK/date-hour.tsv" > "$WORK/date-hour-sorted.tsv" ||
    die 'Cannot sort date-hour data.'
export LOGOPS_DATE_HOURS="$WORK/date-hour-sorted.tsv"

# 日期小时汇总必须和原有小时分布、总请求数一致
if ! awk -F '\t' '
    FNR == NR { if ($1 == "total_requests") total = $3+0; if ($1 == "hourly") hours[$2+0]=$3+0; next }
    { sums[substr($1,12,2)+0]+=$2; sum+=$2 }
    END {
        if (sum+0 != total+0) exit 1
        for (h=0;h<24;h++) if (sums[h]+0 != hours[h]+0) exit 1
    }
' "$WORK/raw.tsv" "$LOGOPS_DATE_HOURS"; then
    die 'Date-hour metric consistency check failed.'
fi

# Module 11: Metric Ordering

if ! {
    awk -F '\t' '
        $1 == "raw_lines" ||
        $1 == "invalid_records" ||
        $1 == "total_requests" ||
        $1 == "unique_ips"
    ' "$WORK/raw.tsv" &&

    awk -F '\t' '$1 == "top_url"' "$WORK/raw.tsv" |
        sort -t $'\t' -k3,3nr -k2,2 |
        awk -v top="$TOP" 'NR <= top' &&

    awk -F '\t' '
        $1 == "status_code" ||
        $1 == "error_5xx" ||
        $1 == "hourly"
    ' "$WORK/raw.tsv"

} > "$WORK/metrics.tsv"; then
    die 'Cannot organize metric results.'
fi

# Module 12: Metric Consistency Check

if ! awk -F '\t' '
    $1 == "raw_lines"       { raw = $3+0 }
    $1 == "invalid_records" { invalid = $3+0 }
    $1 == "total_requests"  { total = $3+0 }
    $1 == "unique_ips"      { unique = $3+0 }
    $1 == "status_code"     { status_sum += $3 }
    $1 == "hourly"          { hourly_sum += $3; hours++ }

    END {
        if (raw != total+invalid ||
            status_sum != total ||
            hourly_sum != total ||
            unique > total ||
            hours != 24)
            exit 1
    }
' "$WORK/metrics.tsv"; then
    die 'Metric consistency check failed.'
fi

log_success 'Metric consistency check passed.'

# Module 13: CSV Report Generation

# 定义 CSV 报告的最终保存路径
CSV="$OUT/summary.csv"

# 从已经完成排序和筛选的统计文件生成 CSV
if ! awk -F '\t' -v top="$TOP" '

# 对 CSV 字段进行转义，避免特殊字符破坏列结构
function csv_field(value, result) {
    result = value

    # 双引号需要转换为两个双引号
    gsub(/"/, "\"\"", result)

    # 如果字段包含逗号、双引号或换行符，则使用双引号包裹
    if (result ~ /[",\r\n]/)
        return "\"" result "\""

    return result
}

BEGIN {
    # 输出统一的三列表头
    print "metric,dimension,value"
}

# 内部辅助指标不写入正式 CSV
$1 == "raw_lines" || $1 == "invalid_records" {
    next
}

# 仅允许输出接口规定的六类指标
$1 ~ /^(total_requests|unique_ips|top_url|status_code|error_5xx|hourly)$/ {

    # 检查字段数量、维度及统计值
    if (NF != 3 || $2 == "" || $3 !~ /^[0-9]+$/)
        exit 1

    # 输出符合 CSV 格式的三列数据
    printf "%s,%s,%s\n", \
        csv_field($1), \
        csv_field($2), \
        csv_field($3)

    # 记录各类指标的数量
    count[$1]++

    next
}

# 出现未定义的指标类型时，判定为异常
{
    exit 1
}

END {
    # 检查核心指标是否唯一
    if (count["total_requests"] != 1 ||
        count["unique_ips"] != 1 ||
        count["hourly"] != 24 ||
        count["top_url"] > top)
        exit 1
}

' "$WORK/metrics.tsv" > "$WORK/summary.csv"; then

    die 'CSV generation or validation failed.'

fi


# Module 14: Markdown Report Generation

REPORT="$OUT/report.md"

# 防止报告路径覆盖输入日志或指向特殊文件
for target in "$CSV" "$REPORT"; do
    if [[ -L "$target" || -d "$target" || "$target" -ef "$LOG" ]]; then
        die "Unsafe report destination: $target"
    fi

    if [[ -e "$target" && ! -f "$target" ]]; then
        die "Invalid report destination: $target"
    fi
done

# 在输出目录所在文件系统创建发布暂存区
PUBLISH="$(mktemp -d -- "$OUT/.logops-publish.XXXXXX")" ||
    die 'Cannot create report staging directory.'

trap 'rm -rf -- "$WORK" "$PUBLISH"' EXIT

# 将已经验证的 CSV 放入暂存区
cat "$WORK/summary.csv" > "$PUBLISH/summary.csv" ||
    die 'Cannot stage CSV report.'

# 初始化 Markdown 错误明细文件
: > "$WORK/error-details.md" ||
    die 'Cannot initialize Markdown error details.'

# 使用统一统计结果及5xx原始记录生成报告
if ! LOGOPS_INPUT="$LOG" \
     LOGOPS_TOP="$TOP" \
     LOGOPS_DETAIL="$WORK/error-details.md" \
     awk -F '\t' '

# 对 Markdown 特殊字符进行转义
function md(s,    i,c,r) {
    r=""

    for(i=1;i<=length(s);i++) {
        c=substr(s,i,1)

        if(c=="&") c="&amp;"
        else if(c=="<") c="&lt;"
        else if(c==">") c="&gt;"
        else if(c=="|") c="&#124;"
        else if(c=="`") c="&#96;"
        else if(c=="\\") c="&#92;"
        else if(c=="*") c="&#42;"
        else if(c=="_") c="&#95;"
        else if(c=="[") c="&#91;"
        else if(c=="]") c="&#93;"
        else if(c=="~") c="&#126;"

        r=r c
    }

    return r
}

# 计算百分比，避免除零错误
function pct(n,d) {
    return d>0 ? 100*n/d : 0
}

# 生成最长20字符的文本条形图
function bar(n,max,    i,k,r) {
    k=max>0 ? int(20*n/max+0.5) : 0

    if(n>0 && k==0)
        k=1

    r=""

    for(i=0;i<k;i++)
        r=r "#"

    return k>0 ? "`" r "`" : "-"
}

# 读取已经排序的统计结果
FILENAME==ARGV[1] {

    if($1=="raw_lines")
        raw=$3+0

    else if($1=="invalid_records")
        invalid=$3+0

    else if($1=="total_requests")
        total=$3+0

    else if($1=="unique_ips")
        unique=$3+0

    else if($1=="top_url") {
        urls[++nu]=$2
        hits[nu]=$3+0
    }

    else if($1=="status_code")
        status[$2]=$3+0

    else if($1=="error_5xx") {
        errors[$2]=$3+0
        error_total+=$3
    }

    else if($1=="hourly") {
        hour[$2+0]=$3+0

        if($3+0>peak)
            peak=$3+0
    }

    next
}

# 读取已收集的5xx原始日志
FILENAME==ARGV[2] {

    sub(/\r$/, "")

    if(split($0,p,"\"")!=7 ||
       split(p[1],meta," ")!=5 ||
       split(p[2],req," ")!=3 ||
       split(p[3],resp," ")!=2 ||
       resp[1] !~ /^5[0-9][0-9]$/) {
        bad=1
        exit 1
    }

    # 保留原始日期、时间和时区
    stamp=substr(meta[4],2) " " substr(meta[5],1,length(meta[5])-1)

    # 提取错误记录的关键信息
    printf "| %d | %s | %s | %s | %s | %s |\n", \
        ++detail,md(stamp),md(meta[1]),md(req[1]), \
        md(req[2]),resp[1] > ENVIRON["LOGOPS_DETAIL"]

    detail_count[resp[1]]++

    next
}

END {

    # 校验5xx明细数量与统计结果一致
    if(bad || detail+0 != error_total+0)
        exit 1

    for(s=500;s<=599;s++)
        if(detail_count[s]+0 != errors[s]+0)
            exit 1

    print "# LogOps / Access Log Report\n"

    # 1. 基础统计
    print "## 1. Overview\n"
    print "| Item | Value |\n| --- | --- |"

    printf "| Input log | %s |\n",md(ENVIRON["LOGOPS_INPUT"])
    printf "| Top N | %s |\n",ENVIRON["LOGOPS_TOP"]
    printf "| Raw records | %d |\n",raw
    printf "| Invalid records | %d |\n",invalid
    printf "| Total requests | %d |\n",total
    printf "| Unique IPs | %d |\n",unique

    # 2. TOP N URL
    print "\n## 2. Top URLs\n"
    print "| Rank | URL | Requests |\n| ---: | --- | ---: |"

    for(i=1;i<=nu;i++)
        printf "| %d | %s | %d |\n",i,md(urls[i]),hits[i]

    if(!nu)
        print "\nNo valid URLs."

    # 3. HTTP 状态码分布
    print "\n## 3. HTTP Status Distribution\n"
    print "| Status | Requests | Share |\n| --- | ---: | ---: |"

    for(s=100;s<=599;s++)
        if(s in status)
            printf "| %d | %d | %.3f%% |\n", \
                s,status[s],pct(status[s],total)

    if(!total)
        print "\nNo valid status codes."

    # 4. 5xx错误统计
    print "\n## 4. 5xx Server Errors\n"

    printf "- Total 5xx errors: %d\n",error_total
    printf "- Error rate: %.3f%%\n",pct(error_total,total)

    print "\n| Status | Errors |\n| --- | ---: |"

    for(s=500;s<=599;s++)
        if(errors[s]>0)
            printf "| %d | %d |\n",s,errors[s]

    if(!error_total)
        print "\nNo 5xx errors."

    # 5. 北京时间24小时趋势
    print "\n## 5. Hourly Trend (UTC+8)\n"
    print "| Hour | Requests | Relative volume |"
    print "| --- | ---: | --- |"

    for(h=0;h<24;h++)
        printf "| %02d:00 | %d | %s |\n", \
            h,hour[h],bar(hour[h],peak)

    # 6. 统计口径

    # 日期与小时明细仅写入 Markdown，不改变 CSV 接口
    print ""
    print "### Date-hour Trend (UTC+8)"
    print ""
    print "Each date with valid requests contains 24 hours; missing hours are zero-filled."
    print ""
    print "| Date and hour (UTC+8) | Requests |"
    print "| --- | ---: |"
    logops_md_file = ENVIRON["LOGOPS_DATE_HOURS"]
    while ((logops_read = (getline logops_row < logops_md_file)) > 0) {
        split(logops_row,logops_fields,"\t")
        printf "| %s | %s |\n",logops_fields[1],logops_fields[2]
    }
    if (logops_read < 0) exit 1
    close(logops_md_file)
    print ""
    print "\n## 6. Analysis Rules\n"

    print "- Total requests include only records accepted by the Combined log parser."
    print "- Invalid records are excluded from all six metrics."
    print "- IPs are deduplicated by exact string; URLs retain query strings."
    print "- Hourly counts aggregate all dates in Beijing time (UTC+8)."
    print "- URL ties are ordered lexically (LC_ALL=C)."
    print "- Error timestamps below retain their original timezone."
    print "- Zero requests are displayed with a 0.000% error rate."

    # 7. 5xx详细记录
    print "\n## 7. 5xx Error Details\n"

    printf "Records: %d (all valid 5xx records).\n",detail+0

    print "\n| No. | Original time | IP | Method | URL | Status |"
    print "| ---: | --- | --- | --- | --- | --- |"

    if(!detail)
        print "\nNo 5xx records."
}

' "$WORK/metrics.tsv" "$WORK/errors.log" \
    > "$PUBLISH/report.md"; then

    die 'Markdown generation or validation failed.'

fi

# 追加完整的5xx错误明细
cat "$WORK/error-details.md" >> "$PUBLISH/report.md" ||
    die 'Cannot append 5xx error details.'

log_success 'Markdown generation and validation passed.'

# Module 15: Report Publication

# 确认两份报告均已成功生成
[[ -s "$PUBLISH/summary.csv" ]] ||
    die 'Generated CSV report is empty.'

[[ -s "$PUBLISH/report.md" ]] ||
    die 'Generated Markdown report is empty.'

# 发布正式报告，禁止将目标解释为目录
mv -fT -- "$PUBLISH/summary.csv" "$CSV" ||
    die "Cannot publish CSV report: $CSV"

mv -fT -- "$PUBLISH/report.md" "$REPORT" ||
    die "Cannot publish Markdown report: $REPORT"

# Module 16: Execution Summary

printf '\nAnalysis results:\n\n'

awk -F '\t' '
BEGIN {
    printf "%-20s %-30s %12s\n","Metric","Dimension","Value"
}
{
    printf "%-20s %-30s %12s\n",$1,$2,$3
}
' "$WORK/metrics.tsv" ||
    die 'Cannot display metric results.'

printf '\n'

log_success 'Log parsing completed.'
log_success 'Six metric categories calculated.'
log_success "CSV report generated: $CSV"
log_success "Markdown report generated: $REPORT"
log_success 'Analysis completed successfully.'

exit 0
