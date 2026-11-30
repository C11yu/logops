# 站点配置模板：监听端口由环境变量 WEB_INTERNAL_PORT 注入，不写死
server {
    listen       __WEB_INTERNAL_PORT__;
    server_name  _;

    root   /usr/share/nginx/html;
    index  index.html;
    charset utf-8;

    # 健康检查：固定 200，不读磁盘、不查上游；不写访问日志，避免污染业务日志
    location = /health {
        access_log off;
        add_header Content-Type text/plain always;
        return 200 "ok\n";
    }

    # 统计结果目录（宿主机 out/ 只读挂载到这里）：
    # /data/summary.csv 为模拟日志结果，/data/real/summary.csv 为真实日志结果
    # 禁止缓存，保证每次刷新拿到 C 最新生成的文件
    location /data/ {
        add_header Cache-Control "no-store" always;
        add_header Content-Type "text/csv; charset=utf-8" always;
        try_files $uri =404;
    }

    # 看板静态资源（随镜像提供，不在 out/ 里，避免 out/ 被写）
    location / {
        try_files $uri $uri/ =404;
    }

    # 隐藏文件不对外
    location ~ ^/\. {
        return 404;
    }
}
