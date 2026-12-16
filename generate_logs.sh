#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C TZ=UTC
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
LOG=data/logs/access.log
COUNT=100000
FORCE=0
usage(){ echo 'Usage: generate_logs.sh [--force] [--help]'; }
while (($#)); do
    case "$1" in
        --help) usage; exit 0;;
        --force) FORCE=1; shift;;
        *) echo "[ERROR] Unknown option: $1" >&2; usage >&2; exit 2;;
    esac
done
mkdir -p data/logs
[[ ! -L "$LOG" && ( ! -e "$LOG" || -f "$LOG" ) ]] || { echo '[ERROR] Invalid log destination' >&2; exit 1; }
if [[ -s "$LOG" && "$FORCE" == 0 ]]; then
    echo '[INFO] access.log exists; skipped.'; exit 0
fi
TMP=$(mktemp data/logs/access.XXXXXX)
trap 'rm -f -- "$TMP"' EXIT
awk -v count="$COUNT" -v now="$(date +%s)" '
BEGIN {
    srand(123)
    n=split("/ /index.html /login /register /about /contact /news /products /search /api/users /api/products /api/login /api/orders /dashboard /profile /logout /help /static/style.css /static/app.js /favicon.ico",urls," ")
    for(i=1;i<=count;i++) {
        ip=sprintf("10.0.%d.%d",int(rand()*4),1+int(rand()*254))
        t=strftime("%d/%b/%Y:%H:%M:%S +0000",now-int(rand()*604800))
        url=urls[1+int(rand()*n)]
        method=(rand()<0.85?"GET":"POST")
        r=rand()*100
        if(r<75) status=200
        else if(r<83) status=301
        else if(r<88) status=304
        else if(r<90) status=403
        else if(r<96) status=404
        else if(r<98) status=500
        else if(r<99) status=502
        else status=503
        bytes=(status==304?0:100+int(rand()*10000))
        printf "%s - - [%s] \"%s %s HTTP/1.1\" %d %d \"-\" \"Mozilla/5.0\"\n",ip,t,method,url,status,bytes
    }
}' > "$TMP" || { echo '[ERROR] Log generation failed' >&2; exit 1; }
[[ $(wc -l < "$TMP") -eq $COUNT ]] || { echo '[ERROR] Incorrect record count' >&2; exit 1; }
chmod 644 "$TMP"
mv -fT -- "$TMP" "$LOG"
echo "[OK] Generated $COUNT records: $LOG"
