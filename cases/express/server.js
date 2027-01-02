// 教学案例：Express 订单 API
// 学什么：路由、JSON 解析、参数校验、统一错误处理、健康检查、优雅退出
const express = require('express');
const app = express();
app.use(express.json({ limit: '100kb' }));

const orders = new Map([[1, { id: 1, item: '示例订单', amount: 100 }]]);
let nextId = 2;

app.get('/health', (req, res) => res.json({ ok: true, uptimeSec: Math.round(process.uptime()) }));
app.get('/api/orders', (req, res) => res.json({ orders: [...orders.values()] }));
app.get('/api/orders/:id', (req, res) => {
  const o = orders.get(Number(req.params.id));
  if (!o) return res.status(404).json({ error: '订单不存在' });
  res.json(o);
});
app.post('/api/orders', (req, res) => {
  const { item, amount } = req.body || {};
  if (!item || typeof amount !== 'number' || amount <= 0)
    return res.status(400).json({ error: 'item 必填，amount 必须是正数' });
  const o = { id: nextId++, item, amount };
  orders.set(o.id, o);
  res.status(201).json(o);
});
app.use((req, res) => res.status(404).json({ error: '路径不存在' }));
app.use((err, req, res, next) => { console.error(err); res.status(500).json({ error: '服务器内部错误' }); });

const port = process.env.PORT || 3000;
const server = app.listen(port, () => console.log(`express-api listening on ${port}`));
process.on('SIGTERM', () => server.close(() => process.exit(0)));
