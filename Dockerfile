# 单 Nginx 容器 —— 固定版本、运行期注入非 root 身份、端口模板化
# 构建期不联网：只复制文件，不执行 apk/apt 安装
# 构建：docker build -t logops-web:1.27 .

FROM nginx:1.27-alpine

# 默认内部端口，仅作为未传变量时的兜底；实际值由运行时环境变量覆盖
# 配置文件中不写死端口，统一用模板占位符 __WEB_INTERNAL_PORT__
ENV WEB_INTERNAL_PORT=8080

# 模板（端口占位）与入口脚本
COPY templates/nginx.conf.tpl /etc/nginx/templates/nginx.conf.tpl
COPY templates/default.conf.tpl /etc/nginx/templates/default.conf.tpl
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

# 文档性声明，实际监听端口由 WEB_INTERNAL_PORT 决定
EXPOSE 8080

# 镜像自带病态探测：不依赖 Compose，单独 docker run 也能看到 health 状态
# 用镜像内 busybox wget，不额外安装 curl
HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# 用渲染后的主配置启动，不改写 /etc/nginx/nginx.conf（避免只读/权限问题）
CMD ["nginx", "-c", "/tmp/nginx/conf/nginx.conf", "-g", "daemon off;"]
