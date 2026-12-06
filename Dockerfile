FROM nginx:1.27-alpine

ARG HOST_UID=1000
ARG HOST_GID=1000

# 时区（日志时间戳与看板小时口径一致，统一北京时间）
RUN apk add --no-cache tzdata \
 && cp /usr/share/zoneinfo/Asia/Shanghai /etc/localtime \
 && echo "Asia/Shanghai" > /etc/timezone

# 看板静态资源随镜像走，不从宿主机挂载
COPY web/ /usr/share/nginx/html/
COPY nginx.conf /etc/nginx/nginx.conf

# 运行期需要的可写目录。/logs 由 compose 挂载，属主必须与宿主 UID 一致
RUN mkdir -p /logs /tmp/nginx \
 && chown -R ${HOST_UID}:${HOST_GID} /logs /tmp/nginx /usr/share/nginx/html \
 && chown -R ${HOST_UID}:${HOST_GID} /etc/nginx/conf.d

COPY entrypoint.sh /entrypoint.sh
RUN chmod 0755 /entrypoint.sh

USER ${HOST_UID}:${HOST_GID}

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT:-8080}/health" || exit 1

ENTRYPOINT ["/entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]