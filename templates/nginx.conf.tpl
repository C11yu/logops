# 由 entrypoint.sh 渲染，端口占位符 __WEB_INTERNAL_PORT__ 会在启动时替换
# 注意：不写 user 指令 —— 容器本身以非 root UID 运行，该指令无意义且会触发告警

worker_processes  auto;

# 错误日志写挂载目录，与访问日志分开
error_log  /logs/error.log  warn;

# PID 放 /tmp：任意非 root UID 都可写，避免 /run 权限问题
pid  /tmp/nginx/nginx.pid;

events {
    worker_connections  1024;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;

    log_format  main  '$remote_addr - $remote_user [$time_local] "$request" '
                      '$status $body_bytes_sent "$http_referer" "$http_user_agent" '
                      'rt=$request_time';

    # 真实访问日志：与模拟日志 access.log 分离
    access_log  /logs/nginx_access.log  main;

    # 非 root 下临时文件目录全部指向 /tmp
    client_body_temp_path  /tmp/nginx/cache/client_body;
    proxy_temp_path        /tmp/nginx/cache/proxy;
    fastcgi_temp_path      /tmp/nginx/cache/fastcgi;
    uwsgi_temp_path        /tmp/nginx/cache/uwsgi;
    scgi_temp_path         /tmp/nginx/cache/scgi;

    sendfile           on;
    keepalive_timeout  65;
    server_tokens      off;

    # 站点配置：渲染产物 + 外部只读片段
    include /tmp/nginx/conf/default.conf;
    include /tmp/nginx/conf/conf.d/*.conf;
}
