# WordPress 案例
启动后打开 http://127.0.0.1:8081 走安装向导（语言、站点标题、管理员账号）。
要点：文章和上传文件在 wp-content 卷、数据在 wp-db 卷，删容器不丢；
数据库端口不对外暴露，密码由实验室注入环境变量，不写死在编排里。
排错：页面报 Error establishing a database connection，先看 db 健康状态与密码是否一致。
