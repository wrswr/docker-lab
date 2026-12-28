// Docker 项目实验室 · 本地 Agent（零依赖 Node）
// 只监听本机；通过 docker.sock 调用宿主机 Docker。案例文件预置预验证（阶段0 CI 全绿）。
const http = require('http');
const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');

const PORT = process.env.PORT || 7071;
const DATA = process.env.DATA_DIR || path.join(__dirname, 'data');
const CASE_DIR = path.join(DATA, 'case-fastapi');
const STATE_FILE = path.join(DATA, 'state.json');
const HOST = process.env.CASE_HOST || 'host.docker.internal';
fs.mkdirSync(DATA, { recursive: true });

const CHAPTERS = [
  { id: 0, title: '地基：终端 / 端口 / HTTP', goal: '看懂命令、端口与一次 HTTP 请求', status: 'planned' },
  { id: 1, title: '镜像与容器', goal: '把一个真实 RESTful 服务装进容器并访问它的接口', status: 'active' },
  { id: 2, title: 'Dockerfile 与构建', goal: '写分层缓存友好的多阶段 Dockerfile', status: 'planned' },
  { id: 3, title: '数据与配置', goal: '用数据卷持久化、用 .env 管配置', status: 'planned' },
  { id: 4, title: '容器网络', goal: '讲清端口映射与服务名 DNS', status: 'planned' },
  { id: 5, title: 'Compose 编排', goal: '一键起全套、健康检查与启动顺序', status: 'planned' },
  { id: 6, title: '数据库与缓存接入', goal: '容器化数据层并验证数据不丢', status: 'planned' },
  { id: 7, title: '注册中心与网关', goal: '搭建服务发现与统一入口', status: 'planned' },
  { id: 8, title: '服务间调用与容错', goal: '配置超时、重试、熔断并验证', status: 'planned' },
  { id: 9, title: '日志、排错与资源限制', goal: '定位启动失败、限制 CPU/内存', status: 'planned' },
  { id: 10, title: '镜像仓库与发布', goal: '打标签、推送、拉取部署', status: 'planned' },
  { id: 11, title: '多节点与集群（选修）', goal: 'kind/k3d 模拟多主机，衔接 K8s', status: 'planned' },
  { id: 12, title: '客户交付与运维', goal: '镜像+compose 一键部署、更新与回滚', status: 'planned' },
];
const NODES = [
  { id: 'image-vs-container', label: '镜像 vs 容器', chapter: 1 },
  { id: 'run-service', label: '把服务跑进容器', chapter: 1 },
  { id: 'port-mapping', label: '端口映射 8000:8000', chapter: 1 },
  { id: 'container-lifecycle', label: '容器启停与状态', chapter: 1 },
  { id: 'logs', label: '看容器日志', chapter: 1 },
  { id: 'localhost-trap', label: '容器内 localhost 陷阱', chapter: 1 },
];

function loadState() {
  try { return JSON.parse(fs.readFileSync(STATE_FILE, 'utf8')); }
  catch { return { ledger: {}, quiz: {}, tasks: {} }; }
}
function saveState(s) { fs.writeFileSync(STATE_FILE, JSON.stringify(s, null, 2)); }
function mark(node, level) { // level: seen < practiced < mastered
  const s = loadState(); const order = { seen: 1, practiced: 2, mastered: 3 };
  if ((order[s.ledger[node]] || 0) < order[level]) s.ledger[node] = level;
  saveState(s); return s;
}
function run(cmd, args, opts = {}) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout: opts.timeout || 600000, maxBuffer: 8 * 1024 * 1024, cwd: opts.cwd, env: { ...process.env, ...(opts.env || {}) } },
      (err, stdout, stderr) => resolve({ ok: !err, code: err ? (err.code ?? 1) : 0, out: (stdout || '') + (stderr || '') }));
  });
}
const composeEnv = { POSTGRES_PASSWORD: 'lab-local-password', JWT_SECRET: 'lab-local-secret-at-least-32-chars-long' };
const compose = (args, timeout) => run('docker', ['compose', ...args], { cwd: CASE_DIR, env: composeEnv, timeout });

async function ensureCase() {
  if (!fs.existsSync(path.join(CASE_DIR, '.git'))) {
    fs.rmSync(CASE_DIR, { recursive: true, force: true });
    let r = await run('git', ['clone', '-q', 'https://github.com/Godde3s/taskflow-api.git', CASE_DIR]);
    if (!r.ok) return r;
    r = await run('git', ['-C', CASE_DIR, 'checkout', '-q', '3d0d741']);
    if (!r.ok) return r;
  }
  // 覆盖教学版编排（原版有 bug，见阶段0报告）
  fs.cpSync(path.join(__dirname, 'cases', 'fastapi'), CASE_DIR, { recursive: true });
  return { ok: true, out: '案例就绪（固定 commit 3d0d741 + 教学版编排）' };
}
async function probe(pathname) {
  try {
    const res = await fetch(`http://${HOST}:8000${pathname}`, { signal: AbortSignal.timeout(4000) });
    const text = (await res.text()).slice(0, 500);
    return { ok: res.ok, status: res.status, body: text };
  } catch (e) { return { ok: false, status: 0, body: String(e.cause?.code || e.message) }; }
}

const api = {
  'GET /api/state': async () => ({ chapters: CHAPTERS, nodes: NODES, state: loadState() }),
  'GET /api/doctor': async () => {
    const v = await run('docker', ['version', '--format', '{{.Server.Version}}'], { timeout: 15000 });
    const c = await run('docker', ['compose', 'version', '--short'], { timeout: 15000 });
    return { docker: v.ok ? v.out.trim() : null, compose: c.ok ? c.out.trim() : null, error: v.ok ? null : v.out.slice(-300) };
  },
  'POST /api/case/start': async () => {
    const e = await ensureCase(); if (!e.ok) return { ok: false, log: e.out.slice(-2000) };
    const r = await compose(['up', '-d', '--build']);
    if (r.ok) { mark('run-service', 'practiced'); mark('image-vs-container', 'seen'); }
    return { ok: r.ok, log: (e.out + '\n' + r.out).slice(-3000) };
  },
  'POST /api/case/stop': async () => {
    if (!fs.existsSync(CASE_DIR)) return { ok: true, log: '案例尚未拉取' };
    const r = await compose(['down'], 120000);
    if (r.ok) mark('container-lifecycle', 'practiced');
    return { ok: r.ok, log: r.out.slice(-2000) };
  },
  'POST /api/case/restart-api': async () => {
    const r = await compose(['restart', 'api'], 120000);
    if (r.ok) mark('container-lifecycle', 'practiced');
    return { ok: r.ok, log: r.out.slice(-2000) };
  },
  'GET /api/case/status': async () => {
    if (!fs.existsSync(CASE_DIR)) return { running: false, ps: '案例尚未拉取', health: null };
    const r = await compose(['ps', '--format', 'json'], 30000);
    const health = await probe('/health');
    return { running: health.ok, ps: r.out.slice(-2000), health };
  },
  'GET /api/case/logs': async () => {
    if (!fs.existsSync(CASE_DIR)) return { log: '案例尚未拉取' };
    const r = await compose(['logs', '--tail=80'], 30000);
    mark('logs', 'seen');
    return { log: r.out.slice(-6000) };
  },
  'POST /api/probe': async (body) => {
    const p = ['/health', '/docs'].includes(body.path) ? body.path : '/health';
    const r = await probe(p);
    if (r.ok) mark('port-mapping', 'practiced');
    return r;
  },
  'POST /api/quiz': async (body) => {
    const answers = { q1: 'b', q2: 'c', q3: 'a' };
    const s = loadState(); let correct = 0;
    for (const [k, v] of Object.entries(answers)) { s.quiz[k] = body[k] === v; if (s.quiz[k]) correct++; }
    saveState(s);
    if (s.quiz.q1) mark('image-vs-container', 'mastered');
    if (s.quiz.q2) mark('localhost-trap', 'mastered');
    if (s.quiz.q3) mark('container-lifecycle', 'mastered');
    return { correct, total: 3, detail: s.quiz };
  },
  'POST /api/task/verify-restart': async () => {
    const h = await probe('/health');
    const s = loadState();
    if (h.ok && s.ledger['container-lifecycle']) { s.tasks.restart = true; saveState(s); mark('run-service', 'mastered'); }
    return { ok: h.ok, health: h, taskDone: !!loadState().tasks.restart };
  },
};

const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8' };
http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const key = `${req.method} ${url.pathname}`;
  try {
    if (api[key]) {
      let body = {};
      if (req.method === 'POST') {
        const chunks = []; for await (const ch of req) chunks.push(ch);
        if (chunks.length) body = JSON.parse(Buffer.concat(chunks).toString() || '{}');
      }
      const data = await api[key](body);
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      return res.end(JSON.stringify(data));
    }
    const file = url.pathname === '/' ? 'index.html' : url.pathname.slice(1);
    const fp = path.join(__dirname, 'public', file);
    if (!fp.startsWith(path.join(__dirname, 'public')) || !fs.existsSync(fp)) { res.writeHead(404); return res.end('not found'); }
    res.writeHead(200, { 'Content-Type': MIME[path.extname(fp)] || 'application/octet-stream' });
    res.end(fs.readFileSync(fp));
  } catch (e) {
    res.writeHead(500, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ ok: false, error: String(e.message || e) }));
  }
}).listen(PORT, '0.0.0.0', () => console.log(`Docker 项目实验室: http://localhost:${PORT}`));
