@echo off
chcp 65001 >nul
cd /d "%~dp0"
if "%LAB_PORT%"=="" set LAB_PORT=7071
rem 改端口：先改 docker-compose.yml 映射左边数字，再设环境变量 LAB_PORT=新端口，两处一致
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
docker compose version >nul 2>nul
if errorlevel 1 (
  echo [失败] 缺少 Compose 插件（docker compose 命令不可用）。
  echo 请更新 Docker Desktop 到最新版（自带 Compose v2），或按官方文档安装 Compose 插件后重试。
  pause
  exit /b 1
)
echo 正在构建并启动实验室（首次拉镜像可能几分钟）...
docker compose up -d --build
if errorlevel 1 (
  echo [失败] 启动失败。常见原因：%LAB_PORT% 端口被占用 / 镜像拉取网络问题。
  echo 可先关掉占用 %LAB_PORT% 的程序，或给 Docker Desktop 配镜像加速后重试。
  echo 查看日志：docker compose logs
  pause
  exit /b 1
)
echo 等待实验室就绪 http://127.0.0.1:%LAB_PORT% ...
where curl >nul 2>nul
if errorlevel 1 (
  rem 旧版 Windows 无 curl.exe：用 PowerShell 探活，避免实验室起来了还误报失败
  for /l %%i in (1,1,60) do (
    powershell -NoProfile -Command "try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 http://127.0.0.1:%LAB_PORT%/ | Out-Null; exit 0 } catch { exit 1 }" && goto ready
    timeout /t 2 >nul
  )
) else (
  for /l %%i in (1,1,60) do (
    curl -fs -o nul http://127.0.0.1:%LAB_PORT%/ && goto ready
    timeout /t 2 >nul
  )
)
echo [失败] 120 秒内实验室没响应。请运行 docker compose logs 看报错后重试。
pause
exit /b 1
:ready
echo 实验室已启动: http://127.0.0.1:%LAB_PORT%
echo 本窗口停住是正常的，看完按任意键关闭，关闭不影响已启动的实验室。
start "" "http://127.0.0.1:%LAB_PORT%"
pause
