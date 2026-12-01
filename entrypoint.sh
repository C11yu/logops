#!/bin/sh
# 容器启动入口：把模板渲染到 /tmp（容器内可写、且任意 UID 都有权限），再交给 nginx
# 不写入 /etc/nginx，也不写入宿主机只读挂载的 conf/
set -eu

PORT="${WEB_INTERNAL_PORT:-8080}"

# 端口必须是数字，避免模板渲染出非法配置
case "${PORT}" in
  ''|*[!0-9]*)
    echo "[entrypoint] WEB_INTERNAL_PORT 不是合法数字: '${PORT}'" >&2
    exit 1
    ;;
esac
if [ "${PORT}" -lt 1 ] || [ "${PORT}" -gt 65535 ]; then
  echo "[entrypoint] WEB_INTERNAL_PORT 超出范围: ${PORT}" >&2
  exit 1
fi

# 渲染输出目录与运行时临时目录（/tmp 为 1777，任意非 root UID 可建子目录）
CONF_DIR=/tmp/nginx/conf
mkdir -p "${CONF_DIR}/conf.d" /tmp/nginx/cache

# 用 busybox sed 做占位替换：镜像自带，构建期不需要装 gettext/envsubst
render() {
  src="$1"
  dst="$2"
  sed "s|__WEB_INTERNAL_PORT__|${PORT}|g" "${src}" > "${dst}"
}

render /etc/nginx/templates/nginx.conf.tpl   "${CONF_DIR}/nginx.conf"
render /etc/nginx/templates/default.conf.tpl "${CONF_DIR}/default.conf"

# 外部只读配置片段（conf/ 挂载到 /etc/nginx/conf.d）：只读复制，不在原目录写入
# 约定：conf/ 里只放 map/upstream/log_format 这类片段，不放 server 块，避免端口冲突
if [ -d /etc/nginx/conf.d ]; then
  for f in /etc/nginx/conf.d/*.conf; do
    [ -e "$f" ] || continue
    cp "$f" "${CONF_DIR}/conf.d/"
  done
fi

# 渲染结果自检：端口占位必须已被替换
if grep -q '__WEB_INTERNAL_PORT__' "${CONF_DIR}/default.conf"; then
  echo "[entrypoint] 模板渲染失败，占位符未被替换" >&2
  exit 1
fi

if [ -n "${NGINX_DRY_RUN:-}" ]; then
  echo "[entrypoint] 已渲染配置："
  echo "----- default.conf -----"
  cat "${CONF_DIR}/default.conf"
  exit 0
fi

exec "$@"
