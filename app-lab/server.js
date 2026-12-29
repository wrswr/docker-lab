// Docker 项目实验室 · 本地 Agent（零依赖 Node）
// 只监听本机；通过 docker.sock 调用宿主机 Docker。案例预置预验证（CI 真跑）。
const http = require('http');
const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');

const PORT = process.env.PORT || 7071;
const DATA = process.env.DATA_DIR || path.join(__dirname, 'data');
const STATE_FILE = path.join(DATA, 'state.json');
const HOST = process.env.CASE_HOST || 'host.docker.internal';
fs.mkdirSync(DATA, { recursive: true });

const SUBJECTS = JSON.parse(fs.readFileSync(path.join(__dirname, 'subjects.json'), 'utf8'));
const findChapter = (sub, id) => { const s = SUBJECTS.find(x => x.id === sub) || SUBJECTS[0]; return s.chapters.find(c => c.id === id); };
const CASES = {
  fastapi: { repo: 'https://github.com/Godde3s/taskflow-api.git', commit: '3d0d741', port: 8000, probe: '/health', okStatus: [200],
    env: { POSTGRES_PASSWORD: 'lab-local-password', JWT_SECRET: 'lab-local-secret-at-least-32-chars-long' } },
  laravel: { repo: 'https://github.com/Sonish2319/url-shortner.git', commit: '13a8c6e', port: 8000, probe: '/api/me', okStatus: [401],
    env: { APP_KEY: 'base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=', DB_PASSWORD: 'lab-local-password', DB_ROOT_PASSWORD: 'lab-root-password' } },
  thinkphp: { repo: 'https://github.com/fastadminnet/fastadmin.git', commit: '58f1e1e', port: 8001, probe: '/', okStatus: [200, 302],
    env: { DB_PASSWORD: 'lab-local-password', DB_ROOT_PASSWORD: 'lab-root-password' } },
};
const caseDir = (name) => path.join(DATA, 'case-' + name);

function loadState() { try { return JSON.parse(fs.readFileSync(STATE_FILE, 'utf8')); } catch { return { ledger: {}, quiz: {}, tasks: {}, last: null }; } }
function saveState(s) { fs.writeFileSync(STATE_FILE, JSON.stringify(s, null, 2)); }
function mark(node, level) {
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
const compose = (name, args, timeout) => run('docker', ['compose', ...args], { cwd: caseDir(name), env: CASES[name].env, timeout });

async function ensureCase(name) {
  const dir = caseDir(name);
  if (!fs.existsSync(path.join(dir, '.git'))) {
    fs.rmSync(dir, { recursive: true, force: true });
    let r = await run('git', ['clone', '-q', CASES[name].repo, dir]);
    if (!r.ok) return r;
    r = await run('git', ['-C', dir, 'checkout', '-q', CASES[name].commit]);
    if (!r.ok) return r;
  }
  fs.cpSync(path.join(__dirname, 'cases', name), dir, { recursive: true }); // 覆盖教学版编排
  return { ok: true, out: `案例 ${name} 就绪（固定 commit ${CASES[name].commit} + 教学版编排）` };
}
async function probeCase(name, pathname) {
  const c = CASES[name];
  try {
    const res = await fetch(`http://${HOST}:${c.port}${pathname || c.probe}`,
      { headers: { Accept: 'application/json' }, redirect: 'manual', signal: AbortSignal.timeout(4000) });
    return { ok: c.okStatus.includes(res.status), status: res.status, body: (await res.text()).slice(0, 400) };
  } catch (e) { return { ok: false, status: 0, body: String(e.cause?.code || e.message) }; }
}
async function probeUrl(url) {
  try {
    const res = await fetch(url, { redirect: 'manual', signal: AbortSignal.timeout(4000) });
    return { ok: res.status < 500, status: res.status, body: (await res.text()).slice(0, 300) };
  } catch (e) { return { ok: false, status: 0, body: String(e.cause?.code || e.message) }; }
}
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
async function waitProbe(name, tries = 30) {
  let p; for (let i = 0; i < tries; i++) { p = await probeCase(name); if (p.ok) return p; await sleep(2000); } return p;
}

// 任务动作：返回 {ok, log}，ok 必须由程序判定（HTTP 断言/命令退出码/输出匹配）
const ACTIONS = {
  'start': async (ch) => { const e = await ensureCase(ch.case); if (!e.ok) return { ok: false, log: e.out.slice(-2000) };
    const r = await compose(ch.case, ['up', '-d', '--build']); if (!r.ok) return { ok: false, log: r.out.slice(-3000) };
    if (ch.case === 'laravel') await compose(ch.case, ['exec', '-T', 'app', 'php', 'artisan', 'migrate', '--force'], 180000);
    const p = await waitProbe(ch.case); return { ok: p.ok, log: e.out + `\n探活 ${CASES[ch.case].probe} -> ${p.status}` }; },
  'stop': async (ch) => { const r = await compose(ch.case, ['down'], 120000); return { ok: r.ok, log: r.out.slice(-1500) }; },
  'status': async (ch) => { const r = await compose(ch.case, ['ps'], 30000); const p = await probeCase(ch.case);
    return { ok: p.ok, log: r.out.slice(-2000) + `\n探活 -> ${p.status}` }; },
  'logs': async (ch) => { const r = await compose(ch.case, ['logs', '--tail=60'], 30000); return { ok: r.ok, log: r.out.slice(-5000) }; },
  'probe': async (ch) => { const p = await probeCase(ch.case); return { ok: p.ok, log: `GET ${CASES[ch.case].probe} -> ${p.status}\n${p.body}` }; },
  'restart-verify': async (ch) => { const r = await compose(ch.case, ['restart', 'api'], 120000); if (!r.ok) return { ok: false, log: r.out.slice(-1500) };
    const p = await waitProbe(ch.case, 20); return { ok: p.ok, log: `api 已重启，探活 -> ${p.status}` }; },
  'exec-port': async () => { const r = await compose('fastapi', ['exec', '-T', 'api', 'python', '-c',
    "import socket; s=socket.create_connection(('db',5432),3); print('connected db:5432'); s.close()"], 60000);
    return { ok: r.ok && r.out.includes('connected'), log: r.out.slice(-1000) }; },
  'exec-dns': async () => { const r = await compose('fastapi', ['exec', '-T', 'api', 'python', '-c',
    "import socket; print('db ->', socket.gethostbyname('db'))"], 60000);
    return { ok: r.ok && r.out.includes('db ->'), log: r.out.slice(-1000) }; },
  'exec-pg': async () => { const r = await compose('fastapi', ['exec', '-T', 'db', 'psql', '-U', 'taskflow', '-d', 'taskflow', '-t', '-c', 'select 1'], 60000);
    return { ok: r.ok && /\b1\b/.test(r.out), log: r.out.slice(-1000) }; },
  'exec-redis': async () => { const r = await compose('fastapi', ['exec', '-T', 'cache', 'redis-cli', 'ping'], 60000);
    return { ok: r.ok && r.out.includes('PONG'), log: r.out.slice(-1000) }; },
  'show-dockerfile': async (ch) => { const f = path.join(__dirname, 'cases', ch.case, 'Dockerfile');
    return { ok: true, log: fs.readFileSync(f, 'utf8') }; },
  'rebuild': async (ch) => { const r = await compose(ch.case, ['build', 'api'], 600000);
    return { ok: r.ok, log: r.out.slice(-2500) }; },
  'show-env': async () => { const r = await compose('fastapi', ['exec', '-T', 'api', 'sh', '-c', 'env | grep -E "ENVIRONMENT|DATABASE_URL|REDIS" | sed "s#://[^@]*@#://***@#"'], 60000);
    return { ok: r.ok && r.out.includes('ENVIRONMENT'), log: r.out.slice(-1000) }; },
  'volume-verify': async () => {
    let r = await compose('fastapi', ['exec', '-T', 'db', 'sh', '-c', 'echo lab-marker > /var/lib/postgresql/data/lab-marker && cat /var/lib/postgresql/data/lab-marker'], 60000);
    if (!r.ok) return { ok: false, log: r.out.slice(-1000) };
    await compose('fastapi', ['restart', 'db'], 120000); await sleep(3000);
    r = await compose('fastapi', ['exec', '-T', 'db', 'cat', '/var/lib/postgresql/data/lab-marker'], 60000);
    return { ok: r.ok && r.out.includes('lab-marker'), log: 'db 重启后标记仍在: ' + r.out.trim() }; },
  'gateway': async () => {
    await run('docker', ['rm', '-f', 'lab-gateway'], { timeout: 30000 });
    const conf = "server{listen 80;location /{proxy_pass http://api:8000;proxy_connect_timeout 2s;proxy_read_timeout 5s;proxy_next_upstream error timeout;}}";
    const r = await run('docker', ['run', '-d', '--name', 'lab-gateway', '--network', 'case-fastapi_default',
      '-p', '8080:80', 'nginx:alpine', 'sh', '-c', `printf '%s' '${conf}' > /etc/nginx/conf.d/default.conf && nginx -g 'daemon off;'`], { timeout: 180000 });
    if (!r.ok) return { ok: false, log: r.out.slice(-1500) };
    let p; for (let i = 0; i < 15; i++) { p = await probeUrl(`http://${HOST}:8080/health`); if (p.ok && p.status === 200) break; await sleep(2000); }
    return { ok: p.status === 200, log: `经网关 GET :8080/health -> ${p.status}\n${p.body}` }; },
  'fault-cycle': async () => {
    await ACTIONS['gateway']();
    await compose('fastapi', ['stop', 'api'], 60000); await sleep(1000);
    const down = await probeUrl(`http://${HOST}:8080/health`);
    await compose('fastapi', ['start', 'api'], 60000);
    let up; for (let i = 0; i < 20; i++) { up = await probeUrl(`http://${HOST}:8080/health`); if (up.status === 200) break; await sleep(2000); }
    return { ok: down.status !== 200 && up.status === 200, log: `停 api 后网关 -> ${down.status}（预期非200，通常502）；恢复 api 后 -> ${up.status}（预期 200）` }; },
  'resource-limit': async () => {
    const ps = await compose('fastapi', ['ps', '-q', 'api'], 30000);
    const id = ps.out.trim().split('\n')[0];
    if (!id) return { ok: false, log: 'api 容器未运行，先运行案例' };
    const u = await run('docker', ['update', '--memory', '512m', '--memory-swap', '512m', id], { timeout: 30000 });
    const st = await run('docker', ['stats', '--no-stream', '--format', '{{.Name}} CPU {{.CPUPerc}} MEM {{.MemUsage}}', id], { timeout: 60000 });
    return { ok: u.ok, log: '已设内存上限 512m\n' + st.out.trim() }; },
  'registry-cycle': async () => {
    await run('docker', ['rm', '-f', 'lab-registry'], { timeout: 30000 });
    let r = await run('docker', ['run', '-d', '--name', 'lab-registry', '-p', '5000:5000', 'registry:2'], { timeout: 180000 });
    if (!r.ok) return { ok: false, log: r.out.slice(-1500) };
    await sleep(3000);
    const img = await compose('fastapi', ['images', '-q', 'api'], 30000);
    const id = img.out.trim().split('\n')[0];
    if (!id) return { ok: false, log: 'api 镜像不存在，先运行案例构建' };
    r = await run('docker', ['tag', id, 'localhost:5000/taskflow:lab-v1'], { timeout: 30000 });
    if (r.ok) r = await run('docker', ['push', 'localhost:5000/taskflow:lab-v1'], { timeout: 300000 });
    if (!r.ok) return { ok: false, log: r.out.slice(-2000) };
    await run('docker', ['rmi', 'localhost:5000/taskflow:lab-v1'], { timeout: 60000 });
    r = await run('docker', ['pull', 'localhost:5000/taskflow:lab-v1'], { timeout: 300000 });
    return { ok: r.ok, log: 'tag lab-v1 -> push 本地仓库 -> 删本地标签 -> pull 回来，全部完成\n' + r.out.slice(-800) }; },
  'inspect-topology': async () => {
    const n = await run('docker', ['network', 'ls', '--format', '{{.Name}}'], { timeout: 30000 });
    const c = await run('docker', ['ps', '--format', '{{.Names}} {{.Status}}'], { timeout: 30000 });
    return { ok: c.ok, log: '网络:\n' + n.out + '\n容器:\n' + c.out }; },

  'code': async (ch, task) => {
    const lang = ch._subject;
    const cmds = {
      python: ['run', '--rm', 'python:3.11-slim', 'python', '-c', task.code],
      php: ['run', '--rm', 'php:8.2-cli', 'php', '-r', task.code],
      go: ['run', '--rm', 'golang:1.22-alpine', 'sh', '-c', 'mkdir -p /tmp/g && cat > /tmp/g/main.go <<\'EOF\'\n' + task.code + '\nEOF\ncd /tmp/g && go mod init lab >/dev/null 2>&1; go run main.go'],
      nginx: ['run', '--rm', 'nginx:alpine', 'sh', '-c', task.code],
      shell: ['run', '--rm', 'alpine:3.20', 'sh', '-c', task.code],
    };
    const r = (lang === 'mysql' || lang === 'redis')
      ? await run('sh', ['-c', task.code], { timeout: 300000 })
      : await run('docker', cmds[lang], { timeout: 300000 });
    return { ok: r.ok && r.out.includes(task.expect), log: r.out.slice(-1500) };
  },
};

const api = {
  'GET /api/state': async () => ({ subjects: SUBJECTS.map(s => ({ ...s, chapters: s.chapters.map(c => ({ ...c, quiz: c.quiz.map(q => ({ q: q.q, options: q.options })) })) })), state: loadState() }),
  'GET /api/doctor': async () => {
    const v = await run('docker', ['version', '--format', '{{.Server.Version}}'], { timeout: 15000 });
    const c = await run('docker', ['compose', 'version', '--short'], { timeout: 15000 });
    return { docker: v.ok ? v.out.trim() : null, compose: c.ok ? c.out.trim() : null, error: v.ok ? null : (v.out.slice(-300) || 'docker 命令无响应') };
  },

  'POST /api/position': async (body) => { const s = loadState(); s.last = { subject: body.subject, chapter: body.chapter }; saveState(s); return { ok: true }; },
  'POST /api/skip': async (body) => { const s = loadState(); s.skipped = s.skipped || {}; const k = body.subject + '-' + body.chapter; if (body.undo) delete s.skipped[k]; else s.skipped[k] = true; saveState(s); return { ok: true, skipped: s.skipped }; },
  'POST /api/reset': async () => { saveState({ ledger: {}, quiz: {}, tasks: {}, last: null, skipped: {} }); return { ok: true }; },
  'GET /api/export': async () => loadState(),
  'POST /api/task': async (body) => {
    const ch = findChapter(body.subject, body.chapter);
    const task = ch && ch.tasks.find(t => t.id === body.task);
    if (!task || !ACTIONS[task.action]) return { ok: false, log: '未知任务' };
    ch._subject = body.subject || 'docker';
    const r = await ACTIONS[task.action](ch, task);
    if (r.ok) { const s = loadState(); s.tasks[task.id] = true; saveState(s); mark(task.node, 'practiced'); }
    return r;
  },
  'POST /api/case': async (body) => { // 章节页通用案例控制：start/stop/status/logs/probe
    const ch = findChapter(body.subject, body.chapter) || SUBJECTS[0].chapters[1];
    if (!ACTIONS[body.action]) return { ok: false, log: '未知操作' };
    return ACTIONS[body.action](ch);
  },
  'POST /api/quiz': async (body) => {
    const ch = findChapter(body.subject, body.chapter);
    if (!ch) return { correct: 0, total: 0 };
    const s = loadState(); let correct = 0;
    ch.quiz.forEach((q, i) => { const ok = body.answers && body.answers[i] === q.answer; s.quiz[`${body.subject}-${ch.id}-${i}`] = ok; if (ok) correct++; });
    saveState(s);
    if (correct === ch.quiz.length) ch.nodes.forEach(n => { if (loadState().ledger[n.id]) mark(n.id, 'mastered'); });
    return { correct, total: ch.quiz.length };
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
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      return res.end(JSON.stringify(await api[key](body)));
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
