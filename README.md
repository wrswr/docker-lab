# Docker 项目实验室 · 案例验证仓库

用途：用 GitHub Actions 真实构建运行教学案例，替代本地 Docker 验证。
每个案例固定上游 commit，叠加 cases/ 下的教学版 Docker 文件，构建、启动、接口断言，失败自动打印容器日志。

案例：FastAPI taskflow-api、Laravel url-shortner、ThinkPHP FastAdmin。
