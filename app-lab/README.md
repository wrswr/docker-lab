# Docker 项目实验室

个人自用学习工具：十科（Docker / Python / PHP / Go / Nginx / MySQL / Redis / Shell 脚本 /
AI 应用 / 服务器与电脑配置），共 68 章、159 个可运行任务、204 道小测试、165 条排错案例、
排查教练、术语表与模型介绍大全。宿主机只需要 Docker + 浏览器，不用装 Node/Python/PHP。

## 启动
- Windows：双击 `start.bat`（会查错并等就绪后自动打开浏览器）
- 或命令行：`docker compose up -d --build`，然后打开 http://127.0.0.1:7071

首次使用：选科 → Docker 科从第 0 章开始 → 看讲解/举例 → 任务「执行并验收」→
小测试「提交答案」→ 学完页面「停止案例」+ `docker compose down` 清理。
完整流程、端口表、备份/恢复（cmd 与 PowerShell 分开）、旧卷迁移、残留资源清理
见 [docs/启动与使用.md](docs/启动与使用.md)。

## 说明
- Agent 本身也跑在容器里，通过 docker.sock 调用宿主机 Docker 拉取并运行案例。
  这等于给该容器宿主机 Docker 的控制权，只在本机自用；7071 与全部案例/演练端口
  （8000/8001/8080/5000/18080/18081/18082）只绑 127.0.0.1，不要改成对外暴露。
- 学习进度与账本存在 Docker 数据卷 `docker-lab-data`，删容器不丢；
  `docker compose down -v` 会连卷一起删、进度全丢，慎用（先「导出进度」备份）。
- 案例：FastAPI / Laravel / ThinkPHP 三个真实项目（固定 commit）+ 教学版编排，
  GitHub Actions 真跑验证；案例数据库/缓存端口不映射宿主机。
- AI 科模型大脑默认 DeepSeek，key 只存本机数据卷；通义/豆包/Kimi/自定义未配置单价时
  费用显示「未配置（未计价，不记 0 元）」。模型介绍页价格统一为输入/输出（每百万 token），
  查不到标待核实，数据日期见页面顶部。
