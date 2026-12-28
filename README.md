# Docker 项目实验室

个人自用学习工具：以大章节目录为纲、真实 RESTful 项目为案例，全部走 Docker，
在项目上动手学，知识账本记录掌握与缺口。目标是学会并能按客户交付标准部署/更新/回滚。

## 文档
- [需求背景](docs/需求背景.md)：为什么做、给谁用、逐条拍板的需求与成功标准
- [开发方案](docs/开发方案.md)：总结性开发方案（章节目录、双模式、阶段划分、风险对策）
- [技术方案](docs/技术方案.md)：架构、当前实现、案例准入与教学版标准化、验证体系

## 目录
- `app-lab/`：实验室 App（阶段 1 第 1 章垂直切片）。宿主机只需 Docker+浏览器：
  进入目录双击 `start.bat` 或 `docker compose up -d --build`，打开 http://localhost:7071
- `cases/`：三案例教学版编排（Laravel/FastAPI/ThinkPHP，固定 commit）
- `ci/run.sh`：CI 验证逻辑（三案例真跑 + App 自验证），每次推送自动运行

## 验证状态
GitHub Actions 全绿：三案例真实构建运行 + HTTP 断言、App 构建启动与经 API 拉起案例均通过。
没真跑过的不宣称跑通。
