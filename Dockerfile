# 单 Nginx 容器（第二周交付版）
# 固定版本、运行期注入非 root 身份、内部端口模板化、构建期不联网
# 构建：docker build -t logops-web:1.27 .

FROM nginx:1.27-alpine

# 未传环境变量时的兜底端口；实际值由运行期 WEB_INTERNAL_PORT 覆盖
ENV WEB_INTERNAL_PORT=8080

# Nginx 配置模板（含端口占位符 __WEB_INTERNAL_PORT__）
COPY templates/nginx.conf.tpl   /etc/nginx/templates/nginx.conf.tpl
COPY templates/default.conf.tpl /etc/nginx/templates/default.conf.tpl

# 入口脚本：渲染模板到 /tmp 后交给 nginx
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

# 看板静态资源随镜像走（out/ 只挂载为 /data，只提供 CSV）
COPY web/ /usr/share/nginx/html/

# 声明服务端口（文档性；实际监听由 WEB_INTERNAL_PORT 决定）
EXPOSE 8080

# 健康检查不依赖 Compose，单独 docker run 也能看 health 状态
HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# 用渲染后的主配置启动，不改写 /etc/nginx/nginx.conf
CMD ["nginx", "-c", "/tmp/nginx/conf/nginx.conf", "-g", "daemon off;"]
