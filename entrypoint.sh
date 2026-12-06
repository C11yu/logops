#!/bin/sh
set -e
: "${WEB_INTERNAL_PORT:=8080}"
export WEB_INTERNAL_PORT

TPL=/etc/nginx/conf.d/default.conf.template
OUT=/tmp/nginx/default.conf

if [ -f "$TPL" ]; then
  sed "s|__WEB_INTERNAL_PORT__|${WEB_INTERNAL_PORT}|g" "$TPL" > "$OUT"
  echo "[entrypoint] 已渲染：listen ${WEB_INTERNAL_PORT}"
else
  echo "[entrypoint] 未找到模板 $TPL" >&2
fi

[ -f /logs/nginx_access.log ] || : > /logs/nginx_access.log 2>/dev/null || true
[ -f /logs/nginx_error.log ]  || : > /logs/nginx_error.log  2>/dev/null || true

exec "$@"
