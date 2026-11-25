# logops

容器化部署示例：Flask 业务服务 + Nginx 反向代理，Docker Compose 统一编排。

## 环境要求
- Docker Engine >= 24，或 Docker Desktop（Windows / macOS，需开启 WSL2 后端）
- Docker Compose v2（docker compose version 输出版本号即满足）

## 一键启动
    cp .env.example .env
    docker compose up -d --build

或直接执行 ./start.sh

启动后访问 http://localhost:8080

## 验证
    docker compose ps
    curl http://localhost:8080
    docker compose logs -f nginx

## 停止与清理
    docker compose down
    docker compose down -v

## 目录结构
Dockerfile             业务应用镜像定义
docker-compose.yml     app 与 nginx 编排
app.py                 后端服务
requirements.txt       依赖清单
nginx/conf/app.conf    反向代理配置
nginx/html/            静态资源
docs/docker-plan.md    技术方案
start.sh / start.bat   一键启动脚本

## 常见问题
1. 端口被占用：修改 .env 中 NGINX_PORT 后重新 docker compose up -d
2. permission denied docker.sock：sudo usermod -aG docker $USER 后重新登录
3. 拉镜像超时：配置 Docker 的 registry-mirrors
4. 缺少 .env：执行 cp .env.example .env
