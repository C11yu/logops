# LogOps 模块接口约定

## 1. 标准路径（来自课程设计任务书）
- 仓库根目录：logops/
- 原始日志：data/logs/access.log
- 输出目录：out/
- 报表：out/report.md、out/summary.csv
- Nginx / cron 配置：conf/
- 环境变量模板：.env.example
- 本机运行配置：.env（不提交 Git）

## 2. 已有变量（当前 .env.example）
- WEB_PORT=8080
- TOP_N=10
- DISK_THRESHOLD=80
- MEM_THRESHOLD=90
- APP_PASSWORD=（由 init.sh 安全生成）

B / C / D 如需新增变量，先在群内确认，再更新模板。

## 3. 各模块输入输出
- B：init.sh 检查依赖、创建目录并生成 .env；重复执行不覆盖配置。
- C：analyze.sh 读取指定日志，输出 report.md 与 summary.csv；
  后续支持 --log、--top、--out 参数。
- D：Dockerfile + compose.yml 提供 web 服务、目录挂载与健康状态。
- 组长：deploy.sh 将构建、启动、等待健康、分析和错误回滚串联。

## 4. 需要集体确认的接口（暂未冻结）
- Compose 服务名：建议 web
- 容器内部端口：由 D 提案，建议用非特权端口 8080
- 健康检查路径：建议 /health，D 确认后统一
- --out 是否表示输出目录：建议统一为目录 out/
- cron 调用命令、日志保存路径：由 B 给出方案

## 5. 共同规范（来自课程要求）
- 脚本能重复运行；提供 --help；必要参数缺失应说明用法并 exit 2。
- 执行失败明确报错，不可静默成功。
- 所有密码和端口从 .env 读取，不把真实密码提交到仓库。
- 使用 bash 与 Docker / Compose，最终运行不依赖在线服务。
- 每个人在自己的 feature/* 分支开发，统一通过 Pull Request 审核。

## 6. 待确认记录
- B：确认初始化脚本读取上述变量名称。
- C：确认 Nginx 日志 combined 格式和报表输出结构。
- D：确认 Web 服务内部端口、健康接口和挂载方式。
