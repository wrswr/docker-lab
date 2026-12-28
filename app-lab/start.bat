@echo off
docker compose up -d --build
echo.
echo Docker 项目实验室已启动: http://localhost:7071
start http://localhost:7071
pause
