@echo off
chcp 65001 >nul
cd /d "%~dp0"
where docker >nul 2>nul
if errorlevel 1 (
  echo [失败] 没找到 docker 命令。请先安装并启动 Docker Desktop，再双击本文件。
  pause
  exit /b 1
)
docker info >nul 2>nul
if errorlevel 1 (
  echo [失败] Docker 没在运行。请先打开 Docker Desktop，等鲸鱼图标变绿/稳定后再双击本文件。
  pause
  exit /b 1
)
echo 正在构建并启动实验室（首次拉镜像可能几分钟）...
docker compose up -d --build
if errorlevel 1 (
  echo [失败] 启动失败。常见原因：7071 端口被占用 / 镜像拉取网络问题。
  echo 可先关掉占用 7071 的程序，或给 Docker Desktop 配镜像加速后重试。
  echo 查看日志：docker compose logs
  pause
  exit /b 1
)
echo 等待实验室就绪 http://localhost:7071 ...
for /l %%i in (1,1,60) do (
  curl -fs -o nul http://localhost:7071/ && goto ready
  timeout /t 2 >nul
)
echo [失败] 120 秒内实验室没响应。请运行 docker compose logs 看报错后重试。
pause
exit /b 1
:ready
echo 实验室已启动: http://localhost:7071
start http://localhost:7071
pause
