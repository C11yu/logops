# Docker 环境与实现方案

## 1 环境检查
    docker version
    docker info
    docker run --rm hello-world
    docker compose version
    docker compose config

判定标准：Client/Server 正常输出；hello-world 运行成功；compose 为 v2.x；config 能打印完整配置。

## 2 基础镜像
业务应用 python:3.11.9-slim（精简、版本固定、可复现）；Nginx nginx:1.27-alpine（轻量、适合反向代理）。

## 3 端口规划
nginx 容器 80 映射宿主机 NGINX_PORT（默认 8080），为唯一对外入口；app 容器 5000 仅 expose 不映射，走 compose 内网。

## 4 挂载设计
./nginx/conf 挂载到 /etc/nginx/conf.d（改配置免重建）；./nginx/html 挂载到 /usr/share/nginx/html；命名卷 app_data 挂载 /app/data 实现数据持久化。

## 5 健康检查
nginx 用 wget 访问 /nginx-health；app 用 python 访问 /health 并设 start_period 20s；nginx 通过 depends_on condition: service_healthy 等待 app 就绪。

## 6 Dockerfile 要点
先拷依赖再拷代码以利用缓存；pip 使用国内源并加 --no-cache-dir；EXPOSE 仅声明；CMD 用 gunicorn；密码一律通过 env 传入。

## 7 Compose 要点
仅 nginx 映射宿主端口；env_file 读取 .env 且不入库；restart: unless-stopped；自定义 bridge 网络支持服务名解析。

## 8 Nginx 要点
proxy_pass http://app:5000 依赖 compose 内网 DNS；转发 Host、X-Real-IP 等头；日志输出 stdout 便于 docker logs；静态资源与健康检查不转发后端。

## 9 交付规范
方案、Dockerfile、compose、nginx 配置、脚本提交到 feature/docker 分支；.env 禁止入库；运行截图微信提交。
