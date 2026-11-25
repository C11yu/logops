@echo off
cd /d %~dp0
if not exist .env copy .env.example .env
docker compose up -d --build
if errorlevel 1 goto fail
docker compose ps
echo 启动完成，访问 http://localhost:8080
pause
exit /b 0
:fail
echo 启动失败，请确认 Docker Desktop 已运行
pause
exit /b 1
