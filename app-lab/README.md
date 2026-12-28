# Docker 项目实验室（阶段 1：第 1 章垂直切片）

本地自用学习工具。宿主机只需要 Docker + 浏览器，不用装 Node/Python/PHP。

## 启动
- Windows：双击 `start.bat`
- 或命令行：`docker compose up -d --build`，然后打开 http://localhost:7071

## 说明
- Agent 本身也跑在容器里，通过 docker.sock 调用宿主机 Docker 拉取并运行案例。
  这等于给该容器宿主机 Docker 的控制权，只在本机自用，不要把 7071 端口暴露到公网（compose 已绑定 127.0.0.1）。
- 学习进度与账本存在 Docker 数据卷 `lab-data`，删容器不丢；`docker compose down -v` 才会清掉。
- 第 1 章案例：Godde3s/taskflow-api（固定 commit 3d0d741）+ 教学版编排，阶段 0 已在 GitHub Actions 真跑验证。
- 案例的数据库/缓存端口不映射到宿主机，只有 api 的 8000 对外。
