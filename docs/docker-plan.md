# Docker 环境与实现方案

## 1 环境准备与检查

### 1.0 环境准备（每台新机器执行一次）

1. 安装 Docker 与 Compose v2：
   ```
   sudo apt update && sudo apt install -y docker.io docker-compose-v2
   ```
2. 将当前用户加入 docker 组（否则连接 /var/run/docker.sock 会报 permission denied）：
   ```
   sudo usermod -aG docker $USER
   ```
3. 重新登录或重启使组权限生效；临时生效可在当前终端执行 `newgrp docker`（仅对该终端有效，重开即失效）。
4. 国内网络建议配置镜像加速，写入 `/etc/docker/daemon.json` 后执行 `sudo systemctl restart docker`：
   ```json
   { "registry-mirrors": ["https://docker.1ms.run", "https://docker.m.daocloud.io"] }
   ```

说明：环境准备属于每台机器的一次性操作，不随代码走；`Dockerfile`、`docker-compose.yml` 与 `nginx` 配置随仓库走，克隆后按本节准备环境即可运行。

### 1.1 可用性检查

```
docker version
docker info
docker run --rm hello-world
docker compose version
docker compose config
```

判定标准：Client/Server 均正常输出；hello-world 运行成功；compose 版本为 v2.x（应为 `docker compose` 而非旧的 `docker-compose`）；`docker compose config` 能打印完整解析后的配置。四项检查结果截图留档，通过微信提交，不入库。

## 2 基础镜像
业务应用 `python:3.11.9-slim`（精简、版本固定、可复现）；Nginx `nginx:1.27-alpine`（轻量、适合反向代理）。均固定到具体版本标签，不使用 `latest`。

## 3 端口规划
nginx 容器 80 映射宿主机 `NGINX_PORT`（默认 8080），为唯一对外入口；app 容器 5000 仅 `expose` 不映射，走 compose 内网。

## 4 挂载设计
`./nginx/conf` 挂载到 `/etc/nginx/conf.d`（改配置免重建）；`./nginx/html` 挂载到 `/usr/share/nginx/html`；命名卷 `app_data` 挂载 `/app/data` 实现数据持久化。配置类挂载统一加 `:ro`，避免容器内误改。

## 5 健康检查
nginx 用 `wget` 访问 `/nginx-health`；app 用 python 请求 `/health` 并设 `start_period: 20s`；nginx 通过 `depends_on: condition: service_healthy` 等待 app 就绪。健康检查只使用容器自带工具，不额外安装 curl。

## 6 Dockerfile 要点
先拷依赖再拷代码以利用构建缓存；pip 使用国内源并加 `--no-cache-dir`；`EXPOSE` 仅声明；CMD 用 gunicorn；密码一律通过环境变量传入，不写进镜像。

## 7 Compose 要点
仅 nginx 映射宿主端口；`env_file` 读取 `.env` 且 `.env` 不入库、只提交 `.env.example`；`restart: unless-stopped`；自定义 bridge 网络支持服务名解析。

## 8 Nginx 要点
`proxy_pass http://app:5000` 依赖 compose 内网 DNS；转发 `Host`、`X-Real-IP` 等头；日志输出 stdout 便于 `docker logs`；静态资源与健康检查不转发后端。

## 9 交付规范
方案、Dockerfile、compose、nginx 配置、脚本提交到 `feature/docker` 分支，不直接修改 main；`.env` 禁止入库；运行截图与环境检查截图通过微信提交。
