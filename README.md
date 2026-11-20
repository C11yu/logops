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

| 成员 | 负责内容 |
| --- | --- |
| 组长（待填写） | Git 仓库管理、deploy.sh、整体集成 |
| 组员 B（待填写） | init.sh、check.sh、cron |
| 组员 C（待填写） | analyze.sh、日志分析 |
| 组员 D（待填写） | Dockerfile、compose.yml、Web 服务 |

## 六、项目进度

当前阶段：项目仓库初始化与 Git 协作环境搭建。

## 七、测试与验收

项目完成后，将按照课程设计要求逐项执行功能测试与现场验收。
