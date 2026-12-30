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
const GLOSSARY = (() => { try { return JSON.parse(fs.readFileSync(path.join(__dirname, 'glossary.json'), 'utf8')); } catch { return { terms: [] }; } })();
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
  if (order[level] >= 2) { // P1-5 遗忘复测：练过即记 learnedAt 并排 1 天复测（已有排期不重置）
    s.learnedAt = s.learnedAt || {}; if (!s.learnedAt[node]) s.learnedAt[node] = Date.now();
    s.review = s.review || {}; if (!s.review[node]) s.review[node] = { stage: 0, nextAt: Date.now() + 86400000 };
  }
  saveState(s); return s;
}
// P1-6 通用错因本：各科答错题/失败任务/误区/预测统一归集
function recordMistake(subject, chapter, kind, ref, label) {
  const s = loadState(); s.mistakes = s.mistakes || [];
  s.mistakes.push({ at: Date.now(), subject, chapter, kind, ref, label });
  if (s.mistakes.length > 300) s.mistakes = s.mistakes.slice(-300);
  saveState(s);
}
const NODE_HOME = {}; SUBJECTS.forEach(sub => sub.chapters.forEach(c => c.nodes.forEach(n => { NODE_HOME[n.id] = { subject: sub.id, chapter: c.id, label: n.label }; })));
// 复测变式题：原题选项轮换一位（改选项变式），服务端判分用同一轮换
function reviewVariant(ch) {
  const q = ch.quiz[0]; const options = q.options.map((_, i) => q.options[(i + 1) % q.options.length]);
  return { q: '复测变式：' + q.q, options, answer: (q.answer - 1 + q.options.length) % q.options.length, explain: q.explain || '回看本章讲解与速查。' };
}
function dueReviews(daysAhead = 0) {
  const s = loadState(); const now = Date.now() + daysAhead * 86400000; const due = [];
  for (const [node, r] of Object.entries(s.review || {})) {
    if (r.nextAt > now || r.stage >= 3) continue;
    const home = NODE_HOME[node]; if (!home) continue;
    const ch = findChapter(home.subject, home.chapter); const v = reviewVariant(ch);
    due.push({ type: 'node', node, ...home, stage: r.stage, nextAt: r.nextAt, q: v.q, options: v.options });
  }
  for (const [ex, v] of Object.entries(s.aiSeen || {})) // AI 看过答案 3 天重出，与通用复测统一展示
    if (v.retryAt <= now) due.push({ type: 'ai-seen', node: ex, subject: 'ai', chapter: 3, label: 'AI练习看过答案重做: ' + ex, stage: 0, nextAt: v.retryAt });
  return due;
}
function mistakesSummary() {
  const s = loadState(); const bySubject = {}, byKind = {};
  (s.mistakes || []).forEach(m => { bySubject[m.subject] = (bySubject[m.subject] || 0) + 1; byKind[m.kind] = (byKind[m.kind] || 0) + 1; });
  return { total: (s.mistakes || []).length, bySubject, byKind, aiMistakes: s.aiMistakes || {}, list: (s.mistakes || []).slice(-100).reverse() };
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

// ===== P0-1 练习库（MySQL/Redis）后端统一拉起 =====
// 固定容器名、端口不外露、命名卷持久化；密码只在后端注入，不写进 subjects.json 任务脚本。
const LAB_MYSQL_PASSWORD = process.env.LAB_MYSQL_PASSWORD || 'labpass';
const LAB_APP_PASSWORD = process.env.LAB_APP_PASSWORD || 'apppass';
const LAB_DB = {
  mysql: { name: 'lab-mysql', image: 'mysql:8.4', volume: 'lab-mysql-data:/var/lib/mysql',
    env: ['-e', 'MYSQL_ROOT_PASSWORD=' + LAB_MYSQL_PASSWORD, '-e', 'MYSQL_DATABASE=lab'] },
  redis: { name: 'lab-redis', image: 'redis:7-alpine', volume: 'lab-redis-data:/data',
    cmd: ['redis-server', '--appendonly', 'yes'] },
};
async function labDbReady(kind) {
  if (kind === 'mysql') { // 真查询判定就绪：初始化期临时服务 ping 会假就绪
    const r = await run('docker', ['exec', '-e', 'MYSQL_PWD=' + LAB_MYSQL_PASSWORD, 'lab-mysql',
      'mysql', '-uroot', '-N', '-e', 'select 1'], { timeout: 15000 });
    return r.ok && r.out.trim() === '1';
  }
  const r = await run('docker', ['exec', 'lab-redis', 'redis-cli', 'ping'], { timeout: 15000 });
  return r.ok && r.out.includes('PONG');
}
// 确保练习库在跑并就绪；返回 {ok, log}，log 区分「起库/拉镜像」与后续「命令报错」
async function ensureLabDb(kind) {
  const db = LAB_DB[kind]; const notes = [];
  const insp = await run('docker', ['inspect', '-f', '{{.State.Running}}', db.name], { timeout: 15000 });
  if (!insp.ok) { // 容器不存在：后端拉起（首次含拉镜像，可能较慢）
    notes.push(`练习库 ${db.name} 不存在，后端拉起中（首次需拉镜像 ${db.image}，慢属正常，不是命令报错）…`);
    const r = await run('docker', ['run', '-d', '--name', db.name, '-v', db.volume, ...(db.env || []), db.image, ...(db.cmd || [])], { timeout: 600000 });
    if (!r.ok) return { ok: false, log: notes.join('\n') + `\n起库失败（拉镜像/启动问题，非学习命令报错）:\n${r.out.slice(-1500)}` };
  } else if (insp.out.trim() !== 'true') {
    notes.push(`练习库 ${db.name} 已停止，后端重新启动…`);
    const r = await run('docker', ['start', db.name], { timeout: 120000 });
    if (!r.ok) return { ok: false, log: notes.join('\n') + `\n起库失败:\n${r.out.slice(-1500)}` };
  }
  for (let i = 0; i < 60; i++) { if (await labDbReady(kind)) break; await sleep(2000); if (i === 59)
    return { ok: false, log: notes.join('\n') + `\n练习库 ${db.name} 120 秒未就绪（多为镜像拉取慢/初始化中），稍后重试本任务即可` }; }
  if (kind === 'mysql') { // 种子数据：任一章独立可跑，不依赖先做第1章（重试防初始化抢跑）
    let seed;
    for (let i = 0; i < 30; i++) {
      seed = await run('docker', ['exec', '-e', 'MYSQL_PWD=' + LAB_MYSQL_PASSWORD, 'lab-mysql', 'mysql', '-uroot', '-e',
        "create database if not exists lab; use lab; create table if not exists t(id int primary key, name varchar(50)); insert into t values(1,'hello-mysql') on duplicate key update name=values(name);"], { timeout: 60000 });
      if (seed.ok) break; await sleep(2000);
    }
    if (!seed.ok) return { ok: false, log: notes.join('\n') + `\n练习库种子数据初始化失败:\n${seed.out.slice(-1000)}` };
  }
  notes.push(`练习库 ${db.name} 就绪（端口不外露，数据在命名卷 ${db.volume.split(':')[0]}）`);
  return { ok: true, log: notes.join('\n') };
}

// ===== P0-2 客户交付演练：部署 v1 → 备份+更新 v2 → 健康检查 → 回滚 v1 =====
const DELIVERY = { app: 'lab-delivery-app', port: 18080, dir: path.join(DATA, 'deploy-lab') };
async function deliveryProbe() { return probeUrl(`http://${HOST}:${DELIVERY.port}/version.txt`); }
async function deliveryBuild(tag, version) {
  fs.mkdirSync(DELIVERY.dir, { recursive: true });
  fs.writeFileSync(path.join(DELIVERY.dir, 'Dockerfile'),
    'FROM nginx:alpine\nCOPY version.txt /usr/share/nginx/html/version.txt\nCOPY index.html /usr/share/nginx/html/index.html\n');
  fs.writeFileSync(path.join(DELIVERY.dir, 'version.txt'), version + '\n');
  fs.writeFileSync(path.join(DELIVERY.dir, 'index.html'), `<h1>客户交付演练 ${version}</h1>\n`);
  return run('docker', ['build', '-t', `lab-delivery:${tag}`, DELIVERY.dir], { timeout: 300000 });
}
async function deliverySwitch(tag) {
  await run('docker', ['rm', '-f', DELIVERY.app], { timeout: 30000 });
  const r = await run('docker', ['run', '-d', '--name', DELIVERY.app, '-p', `${DELIVERY.port}:80`, `lab-delivery:${tag}`], { timeout: 120000 });
  if (!r.ok) return { ok: false, log: `切换到 ${tag} 失败:\n${r.out.slice(-1200)}` };
  let p; for (let i = 0; i < 15; i++) { p = await deliveryProbe(); if (p.status === 200) break; await sleep(1000); }
  return { ok: p.status === 200, status: p.status, version: (p.body || '').trim() };
}

// 任务动作：返回 {ok, log}，ok 必须由程序判定（HTTP 断言/命令退出码/输出匹配）
const ACTIONS = {
  'start-mysql': async () => ensureLabDb('mysql'),
  'start-redis': async () => ensureLabDb('redis'),
  'deploy-tag': async () => {
    const b = await deliveryBuild('lab-v1', 'lab-v1');
    if (!b.ok) return { ok: false, log: '构建 lab-v1 失败:\n' + b.out.slice(-1500) };
    const s = await deliverySwitch('lab-v1');
    return { ok: s.ok && s.version === 'lab-v1',
      log: `部署 v1 完成：镜像 lab-delivery:lab-v1 已打标签并启动，探活 /version.txt -> ${s.status}，线上版本=${s.version}（预期 lab-v1）` };
  },
  'release-new': async () => {
    const before = await deliveryProbe();
    const backupFile = path.join(DATA, 'deploy-lab-backup.txt');
    fs.writeFileSync(backupFile, `backup-at=${new Date().toISOString()} version-before=${(before.body || 'none').trim()}\n`);
    const b = await deliveryBuild('lab-v2', 'lab-v2');
    if (!b.ok) return { ok: false, log: '构建 lab-v2 失败（线上仍是旧版，未切换）:\n' + b.out.slice(-1500) };
    const s = await deliverySwitch('lab-v2');
    return { ok: s.ok && s.version === 'lab-v2',
      log: `更新 v2 完成：已先备份（${backupFile}，更新前版本=${(before.body || 'none').trim()}）→ 构建 lab-delivery:lab-v2 → 切换容器 → 健康检查 /version.txt -> ${s.status}，线上版本=${s.version}（预期 lab-v2）。旧标签 lab-v1 保留可回滚` };
  },
  'delivery-health': async () => {
    const p = await deliveryProbe(); const v = (p.body || '').trim();
    return { ok: p.status === 200 && /^lab-v[12]$/.test(v),
      log: `健康检查 GET :${DELIVERY.port}/version.txt -> ${p.status}，线上版本=${v || '(无响应，先做部署任务)'}` };
  },
  'rollback': async () => {
    const img = await run('docker', ['image', 'inspect', 'lab-delivery:lab-v1'], { timeout: 30000 });
    if (!img.ok) return { ok: false, log: '旧标签 lab-delivery:lab-v1 不存在，先做部署 v1 任务' };
    const s = await deliverySwitch('lab-v1');
    return { ok: s.ok && s.version === 'lab-v1',
      log: `回滚完成：已切回旧标签 lab-delivery:lab-v1，探活 /version.txt -> ${s.status}，线上版本=${s.version}（预期 lab-v1）` };
  },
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
      ai: ['run', '--rm', 'python:3.11-slim', 'python', '-c', task.code],
    };
    if (lang === 'mysql' || lang === 'redis') { // P0-1：先确保练习库就绪，密码后端注入
      const e = await ensureLabDb(lang);
      if (!e.ok) return { ok: false, log: e.log };
      const r = await run('sh', ['-c', task.code],
        { timeout: 300000, env: { LAB_MYSQL_PASSWORD, LAB_APP_PASSWORD } });
      const ok = r.ok && r.out.includes(task.expect);
      return { ok, log: e.log + '\n' + (ok ? r.out.slice(-1200)
        : `学习命令执行未达预期（库已就绪，这是命令/数据问题，不是起库问题）:\n${r.out.slice(-1200)}`) };
    }
    const r = await run('docker', cmds[lang], { timeout: 300000 });
    return { ok: r.ok && r.out.includes(task.expect), log: r.out.slice(-1500) };
  },
};


// ===== AI 科：模型大脑 / 评分 / 错题本 / 模型介绍页 =====
const AI_CFG_FILE = path.join(DATA, 'ai-config.json');
const MODELS_FILE = path.join(DATA, 'models-cache.json');
const AI_PROVIDERS = {
  deepseek: { label: 'DeepSeek', baseUrl: 'https://api.deepseek.com/v1', model: 'deepseek-flash', priceIn: 1, priceOut: 4 },
  qwen: { label: '通义千问', baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', model: 'qwen-plus', priceIn: 0, priceOut: 0 },
  doubao: { label: '豆包', baseUrl: 'https://ark.cn-beijing.volces.com/api/v3', model: '', priceIn: 0, priceOut: 0 },
  kimi: { label: 'Kimi', baseUrl: 'https://api.moonshot.cn/v1', model: 'moonshot-v1-8k', priceIn: 0, priceOut: 0 },
  ollama: { label: '本地 Ollama', baseUrl: 'http://host.docker.internal:11434/v1', model: 'qwen2.5:7b', priceIn: 0, priceOut: 0 },
  custom: { label: '自定义(OpenAI兼容)', baseUrl: '', model: '', priceIn: 0, priceOut: 0 },
};
function loadAiCfg() { try { return JSON.parse(fs.readFileSync(AI_CFG_FILE, 'utf8')); } catch { return { provider: 'deepseek', baseUrl: AI_PROVIDERS.deepseek.baseUrl, model: AI_PROVIDERS.deepseek.model, apiKey: '' }; } }
function bundledModels() { try { return JSON.parse(fs.readFileSync(path.join(__dirname, 'models.json'), 'utf8')); } catch { return { updated: null, models: [] }; } }
async function refreshModels() { // 每日更新：缓存超24h尝试拉仓库 raw 最新 models.json，失败用内置/缓存
  try {
    const cache = JSON.parse(fs.readFileSync(MODELS_FILE, 'utf8'));
    if (Date.now() - cache.fetchedAt < 24 * 3600 * 1000) return cache.data;
  } catch {}
  try {
    const res = await fetch('https://raw.githubusercontent.com/wrswr/docker-lab/main/app-lab/models.json', { signal: AbortSignal.timeout(6000) });
    if (res.ok) { const data = await res.json(); fs.writeFileSync(MODELS_FILE, JSON.stringify({ fetchedAt: Date.now(), data })); return data; }
  } catch {}
  return bundledModels();
}
function findExercise(id) {
  const ai = SUBJECTS.find(x => x.id === 'ai'); if (!ai) return null;
  for (const c of ai.chapters) { const e = (c.exercises || []).find(x => x.id === id); if (e) return { ...e, chapter: c.id }; }
  const r = (ai.reverseBank || []).find(x => x.id === id); if (r) return { ...r, chapter: 3 };
  return null;
}
function scoreExercise(ex, text) {
  const t = String(text || ''); let score = 0; const items = [];
  for (const r of ex.rubric) {
    const hit = r.keywords.some(k => t.toLowerCase().includes(String(k).toLowerCase()));
    if (hit) score += r.points;
    items.push({ label: r.label, points: r.points, got: hit ? r.points : 0, hint: hit ? '达标' : r.missing });
  }
  // 结果验收：格式类硬指标（JSON字段/结构）单独判，刷关键词过不了这一关
  const resultChecks = [
    { label: '结果验收:含结构化输出标记', ok: /JSON|\{[^}]*\}/.test(t) },
    { label: '结果验收:长度达标(≥80字)', ok: t.length >= 80 },
    { label: '结果验收:无许愿式空话', ok: !/尽量|简单说说|看着办|随便/.test(t) },
  ];
  const resultScore = resultChecks.filter(c => c.ok).length;
  return { score, total: ex.rubric.reduce((a, r) => a + r.points, 0), items, resultChecks, resultScore, resultTotal: resultChecks.length };
}

const api = {
  'GET /api/state': async () => ({ subjects: SUBJECTS.map(s => ({ ...s, chapters: s.chapters.map(c => ({ ...c,
      quiz: c.quiz.map(q => ({ q: q.q, options: q.options })),
      pitfalls: (c.pitfalls || []).map(p => ({ title: p.title, q: p.q, options: p.options })),
      tasks: c.tasks.map(t => t.predict ? { ...t, predict: { q: t.predict.q, options: t.predict.options } } : t) })) })),
    state: loadState(), reviewDue: dueReviews(), mistakesSummary: mistakesSummary() }),
  'GET /api/glossary': async () => GLOSSARY,
  'GET /api/mistakes': async () => mistakesSummary(),
  'GET /api/review': async (body, query) => ({ due: dueReviews(Number(query?.get('daysAhead') || 0)) }),
  'POST /api/review': async (body) => { // 复测判分：对→推进 3/7 天阶梯，错→记错因本并 1 天后重出
    const home = NODE_HOME[body.node]; if (!home) return { ok: false, error: '未知节点' };
    const v = reviewVariant(findChapter(home.subject, home.chapter));
    const ok = body.answer === v.answer; const s = loadState(); s.review = s.review || {};
    const cur = s.review[body.node] || { stage: 0, nextAt: Date.now() };
    if (ok) { cur.stage += 1; cur.nextAt = Date.now() + [1, 3, 7][Math.min(cur.stage, 2)] * 86400000; if (cur.stage >= 3) cur.nextAt = Infinity; }
    else cur.nextAt = Date.now() + 86400000;
    s.review[body.node] = cur; saveState(s);
    if (!ok) recordMistake(home.subject, home.chapter, 'review', body.node, '复测答错: ' + home.label);
    if (ok && cur.stage >= 3) mark(body.node, 'mastered');
    return { ok, answer: v.answer, explain: v.explain, stage: cur.stage, nextAt: cur.nextAt === Infinity ? null : cur.nextAt, done: cur.stage >= 3 };
  },
  'POST /api/pitfall': async (body) => {
    const ch = findChapter(body.subject, body.chapter); const p = ch && (ch.pitfalls || [])[body.index];
    if (!p) return { ok: false, error: '未知误区题' };
    const ok = body.answer === p.answer;
    if (!ok) recordMistake(body.subject, body.chapter, 'pitfall', p.title, '误区预测错: ' + p.title);
    return { ok, answer: p.answer, explain: p.explain };
  },
  'GET /api/doctor': async () => {
    const v = await run('docker', ['version', '--format', '{{.Server.Version}}'], { timeout: 15000 });
    const c = await run('docker', ['compose', 'version', '--short'], { timeout: 15000 });
    return { docker: v.ok ? v.out.trim() : null, compose: c.ok ? c.out.trim() : null, error: v.ok ? null : (v.out.slice(-300) || 'docker 命令无响应') };
  },


  'GET /api/models': async () => refreshModels(),
  'GET /api/ai/config': async () => { const c = loadAiCfg(); return { providers: AI_PROVIDERS, provider: c.provider, baseUrl: c.baseUrl, model: c.model, hasKey: !!c.apiKey }; },
  'POST /api/ai/config': async (body) => {
    const c = loadAiCfg();
    if (body.provider && AI_PROVIDERS[body.provider]) { c.provider = body.provider; if (!body.baseUrl) c.baseUrl = AI_PROVIDERS[body.provider].baseUrl; if (!body.model) c.model = AI_PROVIDERS[body.provider].model; }
    if (body.baseUrl != null) c.baseUrl = body.baseUrl;
    if (body.model != null) c.model = body.model;
    if (body.apiKey) c.apiKey = body.apiKey; // key 只存本机数据卷，不进代码不回传
    fs.writeFileSync(AI_CFG_FILE, JSON.stringify(c));
    return { ok: true, provider: c.provider, baseUrl: c.baseUrl, model: c.model, hasKey: !!c.apiKey };
  },
  'POST /api/ai/chat': async (body) => {
    const c = loadAiCfg();
    const messages = body.messages || [{ role: 'user', content: body.prompt || '' }];
    if (!c.apiKey && c.provider !== 'ollama') {
      return { ok: true, offline: true, content: '（离线模拟模式：未填 key。预录输出示例——订单已发货，预计明天送达。填 key 后这里是真实模型回复。）', usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 }, costYuan: 0 };
    }
    try {
      const res = await fetch(c.baseUrl.replace(/\/$/, '') + '/chat/completions', {
        method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + c.apiKey },
        body: JSON.stringify({ model: c.model, messages, temperature: body.temperature ?? 0 }),
        signal: AbortSignal.timeout(60000),
      });
      const j = await res.json();
      if (!res.ok) return { ok: false, error: JSON.stringify(j).slice(0, 400) };
      const u = j.usage || {}; const pr = AI_PROVIDERS[c.provider] || {};
      const costYuan = ((u.prompt_tokens || 0) * (pr.priceIn || 0) + (u.completion_tokens || 0) * (pr.priceOut || 0)) / 1e6;
      const s = loadState(); s.aiUsage = s.aiUsage || { calls: 0, tokens: 0, costYuan: 0 };
      s.aiUsage.calls++; s.aiUsage.tokens += u.total_tokens || 0; s.aiUsage.costYuan += costYuan; saveState(s);
      return { ok: true, offline: false, content: j.choices?.[0]?.message?.content || '', usage: u, costYuan, ledger: s.aiUsage };
    } catch (e) { return { ok: false, error: String(e.message || e) }; }
  },
  'POST /api/ai/score': async (body) => {
    const ex = findExercise(body.exercise); if (!ex) return { ok: false, error: '未知练习' };
    const r = scoreExercise(ex, body.text);
    const s = loadState();
    s.aiVersions = s.aiVersions || {}; (s.aiVersions[body.exercise] = s.aiVersions[body.exercise] || []).push({ at: Date.now(), text: String(body.text || '').slice(0, 4000), score: r.score });
    s.aiMistakes = s.aiMistakes || {};
    r.items.filter(i => i.got === 0).forEach(i => { s.aiMistakes[i.label] = (s.aiMistakes[i.label] || 0) + 1; });
    s.aiScores = s.aiScores || {}; s.aiScores[body.exercise] = Math.max(s.aiScores[body.exercise] || 0, r.score);
    saveState(s);
    return { ok: true, ...r, answer: ex.answer, explanation: ex.explanation, mistakes: s.aiMistakes, versions: s.aiVersions[body.exercise].map(v => ({ at: v.at, score: v.score })) };
  },
  'POST /api/ai/seen': async (body) => { // 主动看答案：标记看过不记掌握，3天后变体重出
    const s = loadState(); s.aiSeen = s.aiSeen || {};
    s.aiSeen[body.exercise] = { at: Date.now(), retryAt: Date.now() + 3 * 24 * 3600 * 1000 };
    saveState(s); return { ok: true, retryAt: s.aiSeen[body.exercise].retryAt };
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
    let predict = null;
    if (task.predict && body.predictAnswer != null) { // P1-7 先预测后验证
      predict = { ok: body.predictAnswer === task.predict.answer, answer: task.predict.answer, explain: task.predict.explain };
      if (!predict.ok) recordMistake(body.subject, body.chapter, 'predict', task.id, '任务预测错: ' + task.label);
    }
    const r = await ACTIONS[task.action](ch, task);
    if (r.ok) { const s = loadState(); s.tasks[task.id] = true; saveState(s); mark(task.node, 'practiced'); }
    else recordMistake(body.subject, body.chapter, 'task', task.id, '任务未通过: ' + task.label);
    return { ...r, predict };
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
    ch.quiz.forEach((q, i) => { const ok = body.answers && body.answers[i] === q.answer; s.quiz[`${body.subject}-${ch.id}-${i}`] = ok; if (ok) correct++;
      else { s.mistakes = s.mistakes || []; s.mistakes.push({ at: Date.now(), subject: body.subject, chapter: ch.id, kind: 'quiz', ref: `${ch.id}-${i}`, label: '小测试答错: ' + q.q }); } });
    saveState(s);
    if (correct === ch.quiz.length) ch.nodes.forEach(n => { if (loadState().ledger[n.id]) mark(n.id, 'mastered'); });
    return { correct, total: ch.quiz.length, details: ch.quiz.map((q, i) => ({ ok: body.answers && body.answers[i] === q.answer, answer: q.answer, explain: q.explain || '回看本章讲解与速查。' })) };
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
      return res.end(JSON.stringify(await api[key](body, url.searchParams)));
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
