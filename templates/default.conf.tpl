server {
    listen __WEB_INTERNAL_PORT__;
    server_name _;

    root  /usr/share/nginx/html;
    index index.html;
    charset utf-8;

    # 健康检查：固定 200，不写访问日志，避免污染业务日志
    location = /health {
        access_log off;
        add_header Content-Type text/plain always;
        return 200 "ok\n";
    }
# 白名单：只放行两份统计 CSV
    location = /data/summary.csv {
        add_header Cache-Control "no-store" always;
        add_header Content-Type "text/csv; charset=utf-8" always;
        try_files $uri =404;
    }

    location = /data/real/summary.csv {
        add_header Cache-Control "no-store" always;
        add_header Content-Type "text/csv; charset=utf-8" always;
        try_files $uri =404;
    }
# /data 下其他文件（report.md、日志、其他 CSV）一律拒绝
    location ^~ /data/ {
        deny all;
        return 403;
    }

    # 看板静态资源（随镜像提供，不在 out/ 里）
    location / {
        try_files $uri $uri/ =404;
    }

    # 隐藏文件不对外
    location ~ ^/\. {
        return 404;
    }

    # 兜底：日志、脚本、配置、文档等非看板文件
    location ~* \.(log|bak|sh|conf|tpl|template|md)$ {
        deny all;
        return 403;
    }
}
