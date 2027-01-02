# Docker 项目实验室

个人自用学习工具：十一科（Docker / Python / PHP / Go / Nginx / MySQL / Redis / Shell 脚本 /
AI 应用 / 服务器与电脑配置 / Node与工程工具链），共 74 章、240 个任务（194 个真跑/操作任务 + 42 个情景判断 + 4 个阅读任务）、222 道小测试、386 条排错案例、
排查教练、术语表与模型介绍大全。宿主机只需要 Docker + 浏览器，不用装 Node/Python/PHP/Git。

## 从零开始（没装 Docker 先看这里）
1. 装 Docker Desktop（Windows/macOS）：https://www.docker.com/products/docker-desktop/
   Windows 安装勾选 WSL 2，登录账号可跳过；Linux 装 Docker Engine + Compose 插件。
   细节（虚拟化/WSL2/最低版本/资源预算）见 [docs/启动与使用.md](docs/启动与使用.md) 第 0 节。
2. 拿代码：GitHub 仓库页 Code → Download ZIP 解压（不用 Git），进入含 start.bat 的
   app-lab 文件夹（解压常多一层目录；别放中文/空格/OneDrive 路径）；
   或装 Git 后 `git clone https://github.com/wrswr/docker-lab.git` 再 `cd docker-lab/app-lab`。
3. 启动：Windows 双击 app-lab 里的 `start.bat`（成功后窗口 pause 停住是正常的，
   按任意键关闭不影响实验室）；macOS/Linux 在 app-lab 目录执行：
```
cd app-lab
docker compose up -d --build
```
   然后打开 http://127.0.0.1:7071 。首次拉镜像约下载 2–5GB、占盘 5–15GB，
   慢可配镜像加速（启动文档第 2 节有 JSON 示例与验证方法）。

首次使用：Docker 科从第 0 章开始 → 先学讲解/举例 → 再做任务「执行并验收」
（代码任务预置代码可改，改错跑不过）→ 小测试「提交答案」→ 最后故障演练/排错
（没学会上来就排错肯定懵）→ 学完页面「停止案例」+ app-lab 目录 `docker compose down`。
推荐顺序、案例操作、扔项目学、端口改法、备份范围、旧卷迁移、prune 警告、卸载清单
全在 [docs/启动与使用.md](docs/启动与使用.md)（唯一使用手册；开发/技术/需求文档是历史记录）。

## 说明
- Agent 本身也跑在容器里，通过 docker.sock（Docker 引擎控制接口）调用宿主机 Docker
  拉取并运行案例，等于持有本机 Docker 控制权，只在本机自用；7071 与全部案例/演练端口
  （7071/8000/8001/8081/8082/8083/8443/8080/5000/18080/18081/18082）只绑 127.0.0.1，不要改成对外暴露。
- 学习进度与账本存在 Docker 数据卷 `docker-lab-data`，删容器不丢；
  `docker compose down -v` 会连卷一起删、进度全丢，慎用（先左侧栏「导出进度」备份；
  导出不含 AI key/案例/导入项目，范围见启动文档第 5 节）。
- 案例共六个：FastAPI / Laravel / ThinkPHP 三个真实项目（固定 commit）+
  WordPress / Express+nginx / 静态站+HTTPS 本地编排，均为教学版编排，
  GitHub Actions 真跑验证（workflow 三 job，新三案例借 job 跑）；案例数据库/缓存端口不映射宿主机。
  本地一键验收在仓库根目录跑 `verify-cases.ps1`（独立项目名，不删你自己的案例数据），
  见 docs/本地真跑验收.md。ThinkPHP 首次打开跳安装页是预期，不要填任何东西。
- AI 科模型大脑默认 DeepSeek，key 只存本机数据卷；通义/豆包/Kimi/自定义未配置单价时
  费用显示「未配置（未计价，不记 0 元）」。模型介绍页价格统一为输入/输出（每百万 token），
  查不到标待核实（needsVerify 字段），币种见 priceCurrency，数据日期见页面顶部。
- 知识点覆盖：180 个节点 180 个全部有任务验收（含情景判断）+小测（coverage 字段），
  阅读确认不等于练过。每章 prereq 字段标前置章节。
