#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
LOG=data/logs/access.log
OUT=out
unset TOP
usage(){ echo 'Usage: analyze.sh [--log PATH] [--top N] [--out DIR] [--help]'; }
die(){ echo "[ERROR] $*" >&2; exit 1; }
bad(){ echo "[ERROR] $*" >&2; usage >&2; exit 2; }

# 参数优先级：命令行 > 环境变量 > .env > 10
while (($#)); do
    case "$1" in
        --help) usage; exit 0;;
        --log|--top|--out)
            [[ -n ${2-} && $2 != --* ]] || bad "Missing value for $1"
            case "$1" in
                --log) LOG=$2;; --top) TOP=$2;; --out) OUT=$2;;
            esac
            shift 2;;
        *) bad "Unknown option: $1";;
    esac
done
if [[ ! -v TOP ]]; then
    if [[ -v TOP_N ]]; then TOP=$TOP_N
    elif [[ -e .env ]]; then
        [[ -f .env && -r .env ]] || die 'Cannot read .env'
        while IFS= read -r line || [[ -n $line ]]; do
            line=${line%$'\r'}
            if [[ $line == TOP_N=* ]]; then TOP=${line#TOP_N=}; fi
        done < .env
    fi
fi
TOP=${TOP-10}
[[ $TOP =~ ^0*([1-9][0-9]*)$ ]] || bad 'TOP N must be a positive integer'
TOP=${BASH_REMATCH[1]}
[[ $LOG == /* ]] || LOG=$PWD/$LOG
[[ $OUT == /* ]] || OUT=$PWD/$OUT
[[ -f $LOG && -r $LOG ]] || die "Log file not found or unreadable: $LOG"
mkdir -p -- "$OUT" || die "Cannot create $OUT"
for target in "$OUT/summary.csv" "$OUT/report.md"; do
    [[ ! -L $target && ! $target -ef $LOG && ( ! -e $target || -f $target ) ]] || die "Unsafe destination: $target"
done
W=$(mktemp -d "$OUT/.analyze.XXXXXX")
trap 'rm -rf -- "$W"' EXIT
: > "$W/details"

# 一次扫描：校验格式、转换时区、累计指标
DETAIL="$W/details" awk '
function md(s) {
    gsub(/&/,"\\&amp;",s); gsub(/</,"\\&lt;",s); gsub(/>/,"\\&gt;",s)
    gsub(/[|]/,"\\&#124;",s); gsub(/`/,"\\&#96;",s); gsub(/\\/,"\\&#92;",s)
    gsub(/[*]/,"\\&#42;",s); gsub(/_/,"\\&#95;",s); gsub(/\[/,"\\&#91;",s); gsub(/\]/,"\\&#93;",s)
    return s
}
function parse(    y,m,d,days,offset,minutes) {
    if(split($0,p,"\"")!=7 || p[7]!~/^[[:space:]]*$/ || p[5]!~/^[[:space:]]+$/) return 0
    if(split(p[1],a," ")!=5 || a[2]!="-") return 0
    if(split(p[2],q," ")!=3 || q[3]!~/^HTTP\/[0-9]+(\.[0-9]+)?$/) return 0
    if(split(p[3],r," ")!=2 || r[1]!~/^[1-5][0-9][0-9]$/ || r[2]!~/^[0-9]+$/) return 0
    if(a[4]!~/^\[/ || split(substr(a[4],2),t,/[\/:]/)!=6) return 0
    if(t[1]!~/^[0-9][0-9]$/ || t[2]!~/^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)$/ || t[3]!~/^[0-9][0-9][0-9][0-9]$/) return 0
    if(t[4]!~/^[0-9][0-9]$/ || t[4]+0>23 || t[5]!~/^[0-9][0-9]$/ || t[5]+0>59 || t[6]!~/^[0-9][0-9]$/ || t[6]+0>59) return 0
    y=t[3]+0; m=int((index("JanFebMarAprMayJunJulAugSepOctNovDec",t[2])-1)/3)+1; d=t[1]+0
    days=(m==2?28+((y%4==0 && y%100!=0)||y%400==0):(m==4||m==6||m==9||m==11?30:31))
    if(y<1 || d<1 || d>days) return 0
    if(a[5]!~/^[+-][0-9][0-9][0-9][0-9]\]$/ || substr(a[5],2,2)+0>23 || substr(a[5],4,2)+0>59) return 0
    offset=substr(a[5],2,2)*60+substr(a[5],4,2)
    if(substr(a[5],1,1)=="-") offset=-offset
    minutes=t[4]*60+t[5]-offset+480
    hour=int(((minutes%1440+1440)%1440)/60)
    stamp=mktime(sprintf("%d %d %d 00 00 00",y,m,d))
    day=strftime("%Y-%m-%d",stamp+minutes*60)
    return 1
}
BEGIN { OFS="\t" }
{
    sub(/\r$/,""); sub(/[[:blank:]]+rt=[0-9]+([.][0-9]+)?[[:blank:]]*$/,"")
    if(!parse()) { invalid++; next }
    total++; ips[a[1]]=1; urls[q[2]]++; status[r[1]]++; hours[hour]++
    dates[day]=1
    date_hours[day,hour]++
    if(r[1]+0>=500) {
        stamp=substr(a[4],2) " " substr(a[5],1,length(a[5])-1)
        printf "| %d | %s | %s | %s | %s | %s |\n",++errors,md(stamp),md(a[1]),md(q[1]),md(q[2]),r[1] > ENVIRON["DETAIL"]
    }
}
END {
    print "raw_lines","all",NR+0; print "invalid_records","all",invalid+0
    print "total_requests","all",total+0; print "unique_ips","all",length(ips)
    for(u in urls) print "top_url",u,urls[u]
    for(s=100;s<=599;s++) if(s in status) print "status_code",s,status[s]
    for(s=500;s<=599;s++) if(s in status) print "error_5xx",s,status[s]
    for(h=0;h<24;h++) print "hourly",sprintf("%02d",h),hours[h]+0
    for(d in dates)
    for(h=0;h<24;h++)
        print "date_hour",sprintf("%s %02d:00",d,h),date_hours[d,h]+0
}' "$LOG" > "$W/raw" || die 'Log analysis failed'

# 排序后统一输出，CSV 与 Markdown 共用同一份统计结果
{
    awk -F '\t' '$1~/^(raw_lines|invalid_records|total_requests|unique_ips)$/' "$W/raw"
    awk -F '\t' '$1=="top_url"' "$W/raw" | sort -t $'\t' -k3,3nr -k2,2 | awk -v n="$TOP" 'NR<=n'
    awk -F '\t' '$1~/^(status_code|error_5xx|hourly)$/' "$W/raw"
    awk -F '\t' '$1=="date_hour"' "$W/raw" | sort -t $'\t' -k2,2
} > "$W/metrics"
CSV="$W/summary.csv" REPORT="$W/report.md" awk -F '\t' '
function csv(s) { gsub(/"/,"\"\"",s); return s~/[",\r\n]/?"\"" s "\"":s }
function md(s) { gsub(/&/,"\\&amp;",s); gsub(/</,"\\&lt;",s); gsub(/>/,"\\&gt;",s); gsub(/[|]/,"\\&#124;",s); gsub(/`/,"\\&#96;",s); gsub(/[*]/,"\\&#42;",s); gsub(/_/,"\\&#95;",s); gsub(/\[/,"\\&#91;",s); gsub(/\]/,"\\&#93;",s); return s }
BEGIN {
    c=ENVIRON["CSV"]; m=ENVIRON["REPORT"]
    print "metric,dimension,value" > c
    print "# LogOps / Access Log Report\n\nValid Combined records only; invalid records excluded. IPs and URLs use exact strings. Hours aggregate all dates in UTC+8.\n\n| Metric | Dimension | Value |\n| --- | --- | ---: |" > m
}
{
    if(NF!=3 || $3!~/^[0-9]+$/) { bad=1; exit 1 }
    if($1=="date_hour") {
    if(!date_count++)
        print "\n## Date-hour Trend (UTC+8)\n\n| Date and hour | Requests |\n| --- | ---: |" > m
    printf "| %s | %s |\n",$2,$3 > m
    date_sum+=$3
    next
}
    printf "| %s | %s | %s |\n",$1,md($2),$3 > m
    if($1!="raw_lines" && $1!="invalid_records") printf "%s,%s,%s\n",$1,csv($2),$3 > c
    if($1=="raw_lines") raw=$3
    if($1=="invalid_records") invalid=$3
    if($1=="total_requests") total=$3
    if($1=="unique_ips") unique=$3
    if($1=="status_code") { ss+=$3; if($2+0>=500) se+=$3 }
    if($1=="error_5xx") e+=$3
    if($1=="hourly") { hs+=$3; nh++ }
    if($1=="top_url") ts+=$3
}
END {
    if(bad || raw!=total+invalid || ss!=total || hs!=total || nh!=24 || unique>total || se!=e || ts>total || date_sum!=total) exit 1
    printf "\n## 5xx Error Details\n\nTotal: %d; Error rate: %.3f%%\n\n| No. | Original time | IP | Method | URL | Status |\n| ---: | --- | --- | --- | --- | --- |\n",e,total?100*e/total:0 > m
    if(!e) print "\nNo 5xx records." > m
}' "$W/metrics" || die 'Report generation or consistency check failed'
cat "$W/details" >> "$W/report.md"
mv -fT -- "$W/summary.csv" "$OUT/summary.csv"
mv -fT -- "$W/report.md" "$OUT/report.md"
echo "[OK] Reports generated: $OUT"
