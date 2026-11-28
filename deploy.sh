#!/usr/bin/env bash
# LogOps 第二周 deploy.sh 框架：只提供 CLI/前置检查，部署功能第三周接入
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

usage() {
    cat <<'USAGE'
用法: ./deploy.sh [--help]

LogOps 一键部署：构建镜像 -> 启动 web -> 等待 healthy -> 分析日志 -> 输出访问地址。

选项:
  --help     显示本帮助并退出（0），不启动服务

说明:
  当前为第二周脚本框架；完整部署流程在第三周接入。
USAGE
}

error() { printf '[ERROR] %s\n' "$*" >&2; }
info() { printf '[INFO] %s\n' "$*"; }

# 先解析参数：保证 --help 不会检查依赖或更改任何文件。
case "$#" in
    0) ;;
    1)
        case "$1" in
            --help) usage; exit 0 ;;
            *) error "未知参数: $1"; usage >&2; exit 2 ;;
        esac
        ;;
    *) error "不支持额外参数"; usage >&2; exit 2 ;;
esac

# 第二周仅执行只读检查；禁止在未接入 C/D 时误报部署成功。
if ! command -v docker >/dev/null 2>&1; then
    error "缺少 Docker；请先安装或检查 PATH"
    exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
    error "Docker Compose v2 不可用"
    exit 1
fi
if ! docker info >/dev/null 2>&1; then
    error "无法连接 Docker daemon；请检查 Docker 服务及当前用户权限"
    exit 1
fi
if [[ ! -f .env ]]; then
    error "缺少 .env；请先运行 ./init.sh"
    exit 1
fi

info "基础环境检查通过。"
error "第二周框架：Compose 启动、等待 healthy、分析和回滚尚未接入；第三周完成。"
exit 3
