# LogOps：基于 Shell 与 Docker 的日志分析服务

## 一、项目简介

本项目是《Unix 与 Linux 系统》课程设计。

项目目标是开发一个基于 Shell 和 Docker 的日志分析服务，实现环境初始化、日志分析、容器部署、自动巡检和异常告警。

## 二、主要功能

- M1：环境初始化（init.sh）
- M2：日志分析与报表生成（analyze.sh）
- M3：Docker 镜像构建（Dockerfile）
- M4：Docker Compose 服务编排（compose.yml）
- M5：自动巡检与一键部署（check.sh、deploy.sh）

## 三、运行环境

- Ubuntu Linux
- Bash
- Docker
- Docker Compose v2

## 四、部署方法

项目开发完成后，通过以下命令执行初始化和部署：

1. ./init.sh
2. ./deploy.sh

注意：目前项目处于初始化阶段，相关功能脚本尚未完成。

## 五、小组分工

| 姓名 | 学号 | 角色 | 负责模块 |
| --- | --- | --- | --- |
| 彭晨怡 | 202421090441 | 组长 / 项目集成 | M5 deploy.sh；GitHub 管理、模块接口协调、整体联调、README、阶段逐项审核、合并与整体集成，设计报告与答辩统筹 |
| 张雅妮 | 202421090425 | 环境初始化与系统巡检 | M1 init.sh；M5 check.sh、异常告警及 cron 定时任务 |
| 李雅楠 | 202421090035 | 日志分析与报表生成 | M2 analyze.sh；10 万行样例日志、六类指标与报表生成 |
| 陈函玉 | 202421090453 | Docker 镜像与 Compose 编排 | M3 Dockerfile；M4 compose.yml、Nginx 配置及健康检查 |

所有成员负责各自模块的开发、测试、运行截图及相应报告内容，最终由组长统一整合。

## 六、项目进度

当前阶段：项目仓库初始化与 Git 协作环境搭建。

## 七、测试与验收

项目完成后，将按照课程设计要求逐项执行功能测试与现场验收。
