# conf/ 目录约定（只读挂载到容器 /etc/nginx/conf.d）

本目录**不参与端口与 server 块定义**，站点配置由 `templates/default.conf.tpl` 渲染生成，端口来自 `WEB_INTERNAL_PORT`。

## 可以放什么

只放**片段级**配置，由主配置以 `include /tmp/nginx/conf/conf.d/*.conf` 引入：

- `map` 块（例如自定义缓存策略映射）
- `upstream` 定义（当前单容器不需要）
- 额外的 `log_format`

## 不要放什么

- 任何 `server { listen ... }` 块：会和渲染出的默认 server 抢同一端口，启动即报 `duplicate listen`。
- 任何需要容器写入的文件：本目录是只读挂载，容器只会**复制**其中的 `*.conf` 到 `/tmp/nginx/conf/conf.d/`，不会原地写入。

## 为什么这样设计

`conf/` 必须保持只读（方案第 4.2 节），而 Nginx 配置又需要按端口动态生成。折中方式：

1. 模板随镜像走（`/etc/nginx/templates/`）；
2. 容器启动时由 `entrypoint.sh` 用 busybox `sed` 渲染到 `/tmp/nginx/conf/`（任意非 root UID 可写）；
3. `conf/` 里的片段被复制到 `/tmp/nginx/conf/conf.d/` 后一起引入。

这样既保证宿主机 `conf/` 全程只读，也不影响端口变量生效。
