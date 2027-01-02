# Express API 案例
启动后访问 http://127.0.0.1:8082/health 与 /api/orders。
要点：外面只露 nginx 的 8082，api 的 3000 只在编排网络内；
nginx 负责转发并带上真实 IP 头，api 以非 root 用户运行。
排错：502 先看 api 容器日志与健康状态，再核对 nginx proxy_pass 服务名。
