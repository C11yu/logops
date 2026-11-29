# 站点配置模板：监听端口由环境变量 WEB_INTERNAL_PORT 注入，不写死
server {
    listen       __WEB_INTERNAL_PORT__;
    server_name  _;

    root   /usr/share/nginx/html;
    index  index.html;
    charset utf-8;

    # 健康检查：固定返回 200，不读磁盘、不查上游；不写访问日志，避免污染业务日志
    location = /health {
        access_log off;
        add_header Content-Type text/plain always;
        return 200 "ok\n";
    }

    # 报表数据：禁止缓存，保证每次读到最新 summary.csv
    location = /summary.csv {
        add_header Cache-Control "no-store" always;
        try_files $uri =404;
    }

    # 静态页面
    location / {
        try_files $uri $uri/ =404;
    }

    # 隐藏文件不对外
    location ~ ^/\. {
        return 404;
    }
}
