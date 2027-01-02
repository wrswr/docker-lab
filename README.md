# Docker 项目实验室

个人自用学习工具：以大章节目录为纲、真实 RESTful 项目为案例，全部走 Docker，
在项目上动手学，知识账本记录掌握与缺口。目标是学会并能按客户交付标准部署/更新/回滚。

现十一科（Docker / Python / PHP / Go / Nginx / MySQL / Redis / Shell 脚本 / AI 应用 /
服务器与电脑配置 / Node与工程工具链），共 74 章、240 个任务（194 个真跑/操作任务 + 42 个情景判断 + 4 个阅读任务）、222 道小测试、386 条排错案例，
另有排查教练、故障注入演练、术语表、模型介绍大全、双模式「扔项目学」与原版/教学版 diff。

## 快速开始
1. 装 Docker Desktop（Windows/macOS，https://www.docker.com/products/docker-desktop/，
   Windows 勾选 WSL 2，登录可跳过；Linux 装 Docker Engine + Compose 插件），启动等鲸鱼图标稳定。
2. 拿代码：GitHub 仓库页 Code → Download ZIP 解压，或 `git clone https://github.com/wrswr/docker-lab.git`。
3. 进入解压/克隆出的 `app-lab/` 双击 `start.bat`（macOS/Linux 在 app-lab 目录
   `docker compose up -d --build`），打开 http://127.0.0.1:7071 选科开学。
学习顺序：先学讲解→再做任务→小测→最后故障演练/排错，没学会上来就排错肯定懵。
首次使用流程、端口表（7071/8000/8001/8081/8082/8083/8443/8080/5000/18080/18081/18082 全绑回环）、
进度存数据卷 `docker-lab-data`（`down -v` 会清掉，先导出备份）；备份/恢复、旧卷迁移与残留资源清理见 [启动与使用](docs/启动与使用.md)。

## 文档
- [需求背景](docs/需求背景.md)：（历史记录）为什么做、给谁用、逐条拍板的需求与成功标准
- [开发方案](docs/开发方案.md)：（历史方案，含已否决的 Java/SQLite 等旧选型，勿按它操作）总结性开发方案
- [技术方案](docs/技术方案.md)：架构、当前实现（十一科现状）、案例准入与教学版标准化、验证体系
- [启动与使用](docs/启动与使用.md)：前置条件、拿代码、首次使用、端口表、数据备份/恢复、清理、常见问题
- [本地真跑验收](docs/本地真跑验收.md)：六案例一键验收脚本（仓库根 `verify-cases.ps1`）与预期结果

## 目录
- `app-lab/`：实验室 App（使用者实际运行的）。`subjects.json` 为十一科章节/任务/排错数据，
  `models.json` 为模型介绍页数据，`glossary.json` 为术语表。
- `cases/`：六案例教学版编排（FastAPI/Laravel/ThinkPHP 固定 commit + WordPress/Express/静态站 HTTPS 本地编排）
- `ci/run.sh`：CI 验证逻辑（六案例真跑 + App 自验证 + 内容断言；workflow 矩阵三 job，新三案例借 job 跑），每次推送自动运行

## 验证状态
GitHub Actions 验证：六案例真实构建运行 + HTTP 断言、App 构建启动与经 API 拉起案例、
各科任务抽验/全跑、排错库与文档内容断言均通过。没真跑过的不宣称跑通；
CI 全绿不等于使用者本机已通（本机拉镜像受网络限制时先配镜像加速）。
