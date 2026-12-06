# conf/ 目录说明

本目录以 **只读** 方式挂载到容器的 `/etc/nginx/conf.d`，容器内无法写入。

## 文件

| 文件 | 作用 |
|---|---|
| `default.conf.template` | 站点配置模板，含端口占位符 `__WEB_INTERNAL_PORT__` |
| `README.md` | 本说明 |

## 端口注入机制

`default.conf.template` 里的 `__WEB_INTERNAL_PORT__` 在容器启动时由 `entrypoint.sh` 用 `envsubst` 替换，
渲染结果写入容器内 `/tmp/nginx/default.conf`，再由 `nginx.conf` 的 `include /tmp/nginx/default.conf;` 加载。

因为 `conf/` 是只读挂载，渲染结果**不能**直接写回本目录，这是刻意设计：
配置源对外只读，运行产物落在容器临时目录，两者分离。

## 修改配置后如何生效

```bash
# 宿主机改了 conf/default.conf.template 之后
docker compose restart web
```

`restart` 会重新执行 entrypoint，重新渲染模板。`nginx -s reload` 不会重渲染模板，改了不生效。

## 注意事项

- 文件名必须以 `.template` 结尾，不能叫 `.conf`。`nginx.conf` 不会去 include 本目录，
  若误存成 `.conf` 也不会被自动加载，但会误导排查。
- 不要在本目录放日志、证书私钥等需要写入或保密的文件。
- 站点根、日志路径等结构性内容写在 `nginx.conf` 与 `compose.yml` 里，不在本目录改。