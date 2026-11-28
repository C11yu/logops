#!/usr/bin/env bash
set -euo pipefail

# 统一语言环境和时区，保证日志时间格式一致
export LC_ALL=C TZ=UTC

# 自动定位项目根目录，避免依赖个人电脑的绝对路径
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# 定义日志路径、默认生成数量和覆盖控制变量
LOG="$ROOT/data/logs/access.log"
COUNT=100000
FORCE=0

# 仅在交互式终端中启用颜色
GREEN=''
RED=''
YELLOW=''
GRAY=''
RESET=''

if [[ -t 1 && -z "${NO_COLOR+x}" ]]; then
    GREEN=$'\033[32m'
    RED=$'\033[31m'
    YELLOW=$'\033[33m'
    GRAY=$'\033[90m'
    RESET=$'\033[0m'
fi

# 统一普通信息输出格式
log_info() {
    printf '%s[INFO]%s %s\n' "$GRAY" "$RESET" "$1"
}

# 统一成功信息输出格式
log_success() {
    printf '%s[ OK ]%s %s\n' "$GREEN" "$RESET" "$1"
}

# 统一警告信息输出格式
log_warn() {
    printf '%s[WARN]%s %s\n' "$YELLOW" "$RESET" "$1"
}

# 统一错误信息输出格式
log_error() {
    printf '%s[FAIL]%s %s\n' "$RED" "$RESET" "$1" >&2
}

# 捕获脚本执行错误并报告所在行号
trap 'log_error "Execution failed at line $LINENO."' ERR

# 显示脚本使用说明
usage() {
    printf 'Usage: %s [OPTIONS]\n\n' "${0##*/}"
    printf 'Generate synthetic Nginx access logs.\n\n'

    printf 'Options:\n'
    printf '  %-14s %s\n' '--help'  'Show usage information'
    printf '  %-14s %s\n' '--force' 'Replace existing sample logs'

    printf '\nDefaults:\n'
    printf '  %-14s %s\n' 'Records' "$COUNT"
    printf '  %-14s %s\n' 'Format'  'Nginx Combined'
    printf '  %-14s %s\n' 'Output'  'data/logs/access.log'
}

# 解析命令行参数
while (( $# > 0 )); do
    case "$1" in
        --help)
            usage
            exit 0
            ;;
        --force)
            FORCE=1
            shift
            ;;
        *)
            log_error "Unknown option: $1"
            usage >&2
            exit 2
            ;;
    esac
done

# 检查日志生成所需的基础命令
for cmd in awk date mkdir mktemp wc mv rm chmod; do
    command -v "$cmd" >/dev/null || {
        log_error "Missing dependency: $cmd"
        exit 1
    }
done

# 自动创建日志目录
mkdir -p "$ROOT/data/logs"

# 默认保留已有日志，防止重复执行时误覆盖数据
if [[ -s "$LOG" && "$FORCE" == 0 ]]; then
    log_warn 'access.log already exists.'
    log_info 'Existing records have been preserved.'
    log_info 'Use --force to regenerate sample logs.'
    exit 0
fi

# 创建临时文件，避免生成失败时留下不完整日志
TMP="$(mktemp "$ROOT/data/logs/access.XXXXXX.tmp")"

# 脚本退出时自动清理临时文件
trap 'rm -f -- "$TMP"' EXIT

# 获取当前 Unix 时间戳
NOW="$(date +%s)"

# 显示本次日志生成的基本配置
printf '\nLogOps · Access Log Generator\n\n'

printf '  %-12s %s\n' 'Format'     'Nginx Combined'
printf '  %-12s %s\n' 'Records'    "$COUNT"
printf '  %-12s %s\n' 'Timezone'   'UTC'
printf '  %-12s %s\n' 'Time range' 'Last 7 days'
printf '  %-12s %s\n' 'Target'     'data/logs/access.log'

printf '\n'
log_info 'Generating access logs...'

# 使用 awk 批量生成模拟访问日志
awk -v count="$COUNT" -v now="$NOW" '
BEGIN {
    # 初始化随机数生成器
    srand(123)

    # 定义模拟访问路径，并获取 URL 数量
    n = split("/ /index.html /login /register /about /contact /news /products /search /api/users /api/products /api/login /api/orders /dashboard /profile /logout /help /static/style.css /static/app.js /favicon.ico", urls, " ")

    # 循环生成指定数量的日志记录
    for (i = 1; i <= count; i++) {

        # 随机生成客户端 IP 地址
        ip = sprintf("10.0.%d.%d", int(rand()*4), 1+int(rand()*254))

        # 生成最近七天内的随机访问时间
        t = strftime("%d/%b/%Y:%H:%M:%S +0000", now-int(rand()*604800))

        # 随机选择 URL 和 HTTP 请求方法
        url = urls[1+int(rand()*n)]
        method = (rand()<0.85 ? "GET" : "POST")

        # 根据概率区间模拟 HTTP 状态码分布
        r = rand()*100

        if (r < 75) status = 200
        else if (r < 83) status = 301
        else if (r < 88) status = 304
        else if (r < 90) status = 403
        else if (r < 96) status = 404
        else if (r < 98) status = 500
        else if (r < 99) status = 502
        else status = 503

        # 模拟响应正文大小，304 响应不包含正文
        bytes = (status == 304 ? 0 : 100+int(rand()*10000))

        # 按 Nginx Combined 标准格式输出日志
        printf "%s - - [%s] \"%s %s HTTP/1.1\" %d %d \"-\" \"Mozilla/5.0\"\n", ip,t,method,url,status,bytes
    }
}' > "$TMP"

# 提示日志生成阶段完成
log_success 'Generation completed.'

# 验证实际生成的日志总行数
ACTUAL="$(wc -l < "$TMP")"

if [[ "$ACTUAL" -ne "$COUNT" ]]; then
    log_error "Expected $COUNT records, got $ACTUAL."
    exit 1
fi

# 设置日志文件权限并保存正式文件
chmod 644 "$TMP"
mv -f -- "$TMP" "$LOG"

# 显示最终运行结果
log_success "$ACTUAL records validated."

printf '\n'
printf '  %-12s %s\n' 'Output' "$LOG"
printf '  %-12s %sSuccess%s\n' 'Status' "$GREEN" "$RESET"
printf '\n'
