#!/usr/bin/env bash
set -u
set -o pipefail
case_name="$1"
fail() {
  echo "::error title=case-$case_name::$1"
  if [ -d app ]; then
    (cd app && docker compose ps -a; docker compose logs --tail=120) > /tmp/case.log 2>&1 || true
    tail -c 6000 /tmp/case.log | sed 's/%/%25/g; s/\r/%0D/g' | awk 'BEGIN{printf "::error title=logs-%s::", "'"$case_name"'"} {printf "%s%%0A", $0} END{print ""}'
  fi
  exit 1
}
python3 ci/check-content.py || fail content-check
check_ok() { python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get("ok") is True else 1)'; }
check_not_ok() { python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get("ok") is False else 1)'; }
case "$case_name" in
  fastapi)
    git clone -q https://github.com/Godde3s/taskflow-api.git app && git -C app checkout -q 3d0d741 || fail clone
    cp -r cases/fastapi/* app/
    export POSTGRES_PASSWORD=$(openssl rand -hex 18) JWT_SECRET=$(openssl rand -hex 32)
    (cd app && docker compose up -d --build) || fail build-up
    ok=0; for i in $(seq 1 30); do curl -fs http://localhost:8000/health >/dev/null && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail health
    curl -fs -o /dev/null http://localhost:8000/docs || fail docs

    (cd app && docker compose down -v) || true
    # 阶段1：实验室 App 自身验证（构建 agent、启动、经 API 拉起案例并断言）
    (cd app-lab && docker compose up -d --build) || fail lab-up
    ok=0; for i in $(seq 1 30); do curl -fs http://localhost:7071/ >/dev/null && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail lab-state
    TOKEN=$(curl -fs http://localhost:7071/ | grep -o "LAB_TOKEN='[a-f0-9]*'" | cut -d"'" -f2)
    [ -n "$TOKEN" ] || fail lab-token
    AUTH="X-Lab-Token: $TOKEN"
    curl -fs -H "$AUTH" http://localhost:7071/api/doctor | grep -q '"docker":"' || fail lab-doctor
    # 安全批断言：无令牌/跨站Origin/坏Host/非JSON POST/diff穿越/导入.. 全部拒绝
    [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:7071/api/state)" = 403 ] || fail sec-no-token
    [ "$(curl -s -o /dev/null -w '%{http_code}' -H "$AUTH" -H 'Origin: https://evil.example' http://localhost:7071/api/state)" = 403 ] || fail sec-origin
    [ "$(curl -s -o /dev/null -w '%{http_code}' -H "$AUTH" -H 'Host: evil.example' http://localhost:7071/api/state)" = 403 ] || fail sec-host
    [ "$(curl -s -o /dev/null -w '%{http_code}' -H "$AUTH" -X POST -H 'Content-Type: text/plain' -d '{}' http://localhost:7071/api/reset)" = 415 ] || fail sec-content-type
    curl -fs -H "$AUTH" 'http://localhost:7071/api/diff?case=../../../data' | check_not_ok || fail sec-diff-traversal
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/import -H 'Content-Type: application/json' -d '{"source":"https://github.com/owner/.."}' | check_not_ok || fail sec-import-dotdot
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"code"}' | check_not_ok || fail sec-case-whitelist
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/config -H 'Content-Type: application/json' -d '{"provider":"custom","baseUrl":"http://192.168.1.5/v1","apiKey":"sk-x"}' | check_not_ok || fail sec-baseurl-intranet
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/config -H 'Content-Type: application/json' -d '{"provider":"custom","baseUrl":"https://[::1]/v1","apiKey":"sk-x"}' | check_not_ok || fail sec-baseurl-ipv6
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/config -H 'Content-Type: application/json' -d '{"provider":"custom","baseUrl":"https://[::ffff:127.0.0.1]/v1","apiKey":"sk-x"}' | check_not_ok || fail sec-baseurl-ipv6mapped
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/import-state -H 'Content-Type: application/json' -d '{"state":{"ledger":{},"tasks":{},"mistakes":[null]}}' | check_not_ok || fail data-bad-import
    curl -fs -H "$AUTH" http://localhost:7071/api/state >/dev/null || fail data-bad-import-no-crash
    grep -q 'curl -fs' app-lab/start.bat || fail data-startbat-curlf
    grep -rq '127.0.0.1:' app-lab/cases/fastapi/docker-compose.yml app-lab/cases/laravel/docker-compose.yml app-lab/cases/thinkphp/docker-compose.yml app-lab/cases/wordpress/docker-compose.yml app-lab/cases/express/docker-compose.yml app-lab/cases/static/docker-compose.yml || fail sec-loopback-ports
    grep -q 'APP_DEBUG: "false"' app-lab/cases/laravel/docker-compose.yml || fail sec-app-debug
    grep -q 'name: docker-lab-data' app-lab/docker-compose.yml || fail data-fixed-volume
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"start"}' | check_ok || fail lab-case-start
    ok=0; for i in $(seq 1 30); do curl -fs -H "$AUTH" -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"probe"}' | check_ok && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail lab-probe

    # 全章节任务抽验：DNS/数据库/缓存/网关/仓库/小测试
    for t in "4 t4-dns" "6 t6-pg" "6 t6-redis" "7 t7-gateway" "8 t8-fault" "9 t9-stats" "10 t10-registry"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$2")
      curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":$1,\"task\":\"$2\",\"predictAnswer\":$ans}" | check_ok || fail "lab-task-$2"
    done
    curl -fs -H "$AUTH" http://localhost:7071/api/state | grep -q '"id":12' || fail lab-chapters

    # P2批次1抽验：Docker主线项目级任务+结业清单
    for t in "1 t1-p2-nonroot-size" "2 t2-p2-cache-slim" "3 t3-p2-env-secret" "3 t3-p2-backup-restore" "4 t4-p2-network-guard" "5 t5-p2-compose-health" "6 t6-p2-db-cache-persist" "7 t7-p2-gateway-route" "8 t8-p2-resilience" "9 t9-p2-fault-inject" "10 t10-p2-registry-tag" "11 t11-p2-topology" "12 t12-p2-delivery-backup" "13 t13-capstone"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$2")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":$1,\"task\":\"$2\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 1500; echo; echo "$resp" | check_ok || fail "p2-$2 $(echo "$resp" | head -c 1200)"
    done
    # AI 科抽验：models 接口 / 规则评分 / 反推题库 / 答案讲解 / 演示任务全跑
    curl -fs -H "$AUTH" http://localhost:7071/api/models | grep -q '"models"' || fail lab-ai-models
    curl -fs -H "$AUTH" http://localhost:7071/api/ai/config | grep -q 'deepseek' || fail lab-ai-config
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/score -H 'Content-Type: application/json' -d '{"exercise":"ai2-e1","text":"角色：你是PHP审查员。步骤：第一步查注入第二步查XSS。约束：禁止编造。输出格式：JSON {issues:[{line,fix}]}。验收：检查行号齐全。"}' | grep -q '"score":100' || fail lab-ai-score
    curl -fs -H "$AUTH" http://localhost:7071/api/state > /tmp/state.json || fail lab-ai-state
    grep -q '"reverseBank"' /tmp/state.json || fail lab-ai-reverse
    grep -q 'rev-12' /tmp/state.json || fail lab-ai-reverse-count
    grep -q '"explanation"' /tmp/state.json && fail lab-ai-explain-leak || true
    for t in "ai 1 ai1-t1" "ai 1 ai1-t2" "ai 2 ai2-t1" "ai 2 ai2-t2" "ai 3 ai3-t1" "ai 3 ai3-t2" "ai 4 ai4-t1" "ai 4 ai4-t2" "ai 5 ai5-t1" "ai 5 ai5-t2" "ai 6 ai6-t1" "ai 6 ai6-t2" "ai 7 ai7-t1" "ai 7 ai7-t2" "ai 8 ai8-t1" "ai 8 ai8-t2" "ai 9 ai9-t1" "ai 9 ai9-t2" "ai 10 ai10-t1" "ai 10 ai10-t2" "ai 11 ai11-t1" "ai 11 ai11-t2" "ai 12 ai12-t1" "ai 12 ai12-t2"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$3")
      curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\",\"predictAnswer\":$ans}" | check_ok || fail "lab-task-$3"
    done

    for t in "python 1 py1-t1" "python 1 py1-t2" "python 2 py2-t1" "python 3 py3-t1" "python 3 py3-t2" "python 4 py4-t1" "python 4 py4-t2" "python 5 py5-t1" "python 6 py6-t1" "php 1 php1-t1" "php 1 php1-t2" "php 2 php2-t1" "php 3 php3-t1" "php 4 php4-t1" "php 5 php5-t1" "go 1 go1-t1" "go 2 go2-t1" "go 3 go3-t1" "go 4 go4-t1" "nginx 1 ng1-t1" "nginx 2 ng2-t1" "nginx 3 ng3-t1" "nginx 4 ng4-t1" "mysql 1 my1-t1" "mysql 2 my2-t1" "mysql 3 my3-t1" "mysql 4 my4-t1" "mysql 5 my5-t1" "redis 1 rd1-t1" "redis 2 rd2-t1" "redis 3 rd3-t1" "redis 4 rd4-t1" "shell 1 sh1-t1" "shell 1 sh1-t2" "shell 2 sh2-t1" "shell 2 sh2-t2" "shell 3 sh3-t1" "shell 3 sh3-t2" "shell 4 sh4-t1" "python 6 py6-t2" "php 5 php5-t2" "go 4 go4-t2" "nginx 4 ng4-t2" "mysql 5 my5-t2" "redis 4 rd4-t2" "shell 4 sh4-t2"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$3")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\",\"predictAnswer\":$ans}"); echo "$resp" | check_ok || fail "lab-task-$3 $(echo "$resp" | head -c 800)"
    done
    # P0 抽验：短 expect 清零 / 删练习库容器+卷后后续章自动起库 / D12 更新回滚链路
    python3 - <<'PYEOF' || fail p0-short-expect
import json,sys
subs=json.load(open('app-lab/subjects.json'))
short=[(s['id'],t['id'],t['expect']) for s in subs for ch in s['chapters'] for t in ch['tasks']
       if t.get('expect') is not None and len(str(t['expect']))<=4]
hard=[t['id'] for s in subs if s['id'] in ('mysql','redis') for ch in s['chapters'] for t in ch['tasks']
      if 'labpass' in (t.get('code') or '') or 'docker run' in (t.get('code') or '')]
print('short-expect',short,'hardcoded-db',hard)
sys.exit(1 if short or hard else 0)
PYEOF
    docker rm -f lab-mysql lab-redis >/dev/null 2>&1 || true
    docker volume rm lab-mysql-data lab-redis-data >/dev/null 2>&1 || true
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d '{"subject":"mysql","chapter":3,"task":"my3-t1"}' | check_ok || fail p0-mysql-auto-start
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d '{"subject":"redis","chapter":3,"task":"rd3-t1"}' | check_ok || fail p0-redis-auto-start
    for t in t12-deploy t12-release t12-health t12-rollback; do
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$t")
      curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":12,\"task\":\"$t\",\"predictAnswer\":$ans}" | check_ok || fail "p0-$t"
    done
    # P1 抽验：pitfalls 数据/术语表/错因汇总/复测到期逻辑/任务分层
    curl -fs -H "$AUTH" http://localhost:7071/api/state > /tmp/state.json || fail p1-state
    grep -q '"pitfalls"' /tmp/state.json || fail p1-pitfalls
    grep -q 'localhost 陷阱' /tmp/state.json || fail p1-pitfall-content
    grep -q '"tier":"排错"' /tmp/state.json || fail p1-tier
    curl -fs -H "$AUTH" http://localhost:7071/api/glossary | grep -q 'Model Context Protocol' || fail p1-glossary
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/pitfall -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"index":0,"answer":0}' | grep -q '"explain"' || fail p1-pitfall-grade
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/quiz -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"answers":[9,9,9]}' >/dev/null || fail p1-quiz
    curl -fs -H "$AUTH" http://localhost:7071/api/mistakes | grep -q '"pitfall"' || fail p1-mistakes
    curl -fs -H "$AUTH" 'http://localhost:7071/api/review?daysAhead=2' | grep -q '复测变式' || fail p1-review-variant
    # P2批次2抽验：语言/中间件实战加深 + AI真实链路四项
    for t in "python 6 py6-p2-service" "php 5 php5-p2-service" "go 4 go4-p2-service" "nginx 4 ng4-p2-service" "mysql 5 my5-p2-service" "redis 4 rd4-p2-service" "shell 4 sh4-p2-service" "ai 4 ai4-p2-chat" "ai 4 ai4-p2-tools" "ai 7 ai7-p2-rag" "ai 9 ai9-p2-attack"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$3")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 800; echo; echo "$resp" | check_ok || fail "p2b2-$3 $(echo "$resp" | head -c 800)"
    done
    for k in chat rag tools attack; do
      curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/real -H 'Content-Type: application/json' -d "{\"kind\":\"$k\"}" | check_ok || fail "p2b2-ai-real-$k"
    done
    # P2批次3抽验：原版/教学版diff + 双模式扔项目学扫描
    curl -fs -H "$AUTH" 'http://localhost:7071/api/diff?case=fastapi' > /tmp/diff.json || fail p2b3-diff
    grep -q 'alembic' /tmp/diff.json || fail p2b3-diff-notes
    grep -q 'docs.docker.com' /tmp/diff.json || fail p2b3-diff-doc
    curl -fs -H "$AUTH" 'http://localhost:7071/api/diff?case=thinkphp' | grep -q '教学版' || fail p2b3-diff-thinkphp
    resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/import -H 'Content-Type: application/json' -d '{"source":"https://github.com/Godde3s/taskflow-api"}'); echo "$resp" | head -c 800; echo
    echo "$resp" | grep -q '"admitted":true' || fail "p2b3-import-admitted $(echo "$resp" | head -c 800)"
    echo "$resp" | grep -q 'FastAPI' || fail p2b3-import-framework
    echo "$resp" | grep -q '.lab' || fail p2b3-import-draft
    # 排查能力抽验：案例计数下限 + 排查教练评分 + 故障注入真跑恢复
    curl -fs -H "$AUTH" http://localhost:7071/api/state > /tmp/state.json || fail ts-state
    python3 - <<'PY' || fail ts-counts
import json
d=json.load(open('/tmp/state.json'))
for s in d['subjects']:
    n=len(s.get('troubleshooting',[]))
    assert n>=(20 if s['id']=='ai' else 15), (s['id'],n)
    assert all(t.get('severity') and t.get('commands') and t.get('verify') for t in s['troubleshooting']), s['id']
    f=sum(1 for c in s['chapters'] for t in c['tasks'] if t.get('action')=='fault')
    assert f>=3, (s['id'],f)
assert sum(len(s['troubleshooting']) for s in d['subjects'])>=140
print('ts-counts-ok')
PY
    curl -fs -H "$AUTH" http://localhost:7071/api/coach | grep -q 'coach-site-down' || fail coach-list
    curl -fs -H "$AUTH" http://localhost:7071/api/coach > /tmp/coach.json || fail coach-list2
    python3 - <<'PYEOF' || fail coach-no-index
import json
d=json.load(open('/tmp/coach.json'))
assert all(isinstance(x,str) for c in d['scenarios'] for x in c['steps']), 'coach steps must be text, no index leak'
print('coach-no-index-ok')
PYEOF
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/coach/score -H 'Content-Type: application/json' -d '{"id":"coach-502","order":["直连后端端口确认活着","看 nginx error.log","核对 upstream 地址端口","查后端日志","reload 后探活验证"]}' | grep -q '"score":100' || fail coach-score
    for spec in "docker 9 fault-docker-exit" "docker 9 fault-docker-502" "docker 9 fault-docker-volume" "python 5 fault-python-env" "php 1 fault-php-white" "go 4 fault-go-build" "nginx 4 fault-nginx-conf" "mysql 5 fault-mysql-pass" "redis 4 fault-redis-down" "shell 3 fault-shell-crlf" "ai 9 fault-ai-inject" "python 5 fault-python-module" "python 4 fault-python-json" "php 1 fault-php-type" "php 2 fault-php-memory" "go 2 fault-go-nilmap" "go 4 fault-go-json" "nginx 4 fault-nginx-413" "nginx 1 fault-nginx-root404" "mysql 1 fault-mysql-duplicate" "mysql 4 fault-mysql-table" "redis 1 fault-redis-wrongtype" "redis 2 fault-redis-oom" "shell 3 fault-shell-perm" "shell 4 fault-shell-pipefail" "ai 1 fault-ai-context" "ai 4 fault-ai-json-truncate" "server 5 fault-server-port" "server 7 fault-server-cert"; do
      set -- $spec
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); print([t['predict']['answer'] for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0])" "$3")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 800; echo
      echo "$resp" | check_ok || fail "fault-$3 $(echo "$resp" | head -c 800)"
    done
    wans=$(python3 -c "import json; subs=json.load(open('app-lab/subjects.json')); a=[t['predict']['answer'] for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']=='fault-docker-exit'][0]; print((a+1)%3)")
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":9,\"task\":\"fault-docker-exit\",\"predictAnswer\":$wans}" | check_not_ok || fail fault-wrong-choice
    # 服务器与电脑配置科抽验：10章任务全跑 + DNS故障演练 + 计数
    for t in "server 1 sv1-t1" "server 1 sv1-t2" "server 2 sv2-t1" "server 2 sv2-t2" "server 3 sv3-t1" "server 3 sv3-t2" "server 4 sv4-t1" "server 4 sv4-t2" "server 5 sv5-t1" "server 5 sv5-t2" "server 6 sv6-t1" "server 6 sv6-t2" "server 6 sv6-t3" "server 7 sv7-t1" "server 7 sv7-t2" "server 8 sv8-t1" "server 8 sv8-t2" "server 9 sv9-t1" "server 9 sv9-t2" "server 10 sv10-t1"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$3")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 600; echo; echo "$resp" | check_ok || fail "server-task-$3 $(echo "$resp" | head -c 600)"
    done
    ans=$(python3 -c "import json; subs=json.load(open('app-lab/subjects.json')); print([t['predict']['answer'] for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']=='fault-server-dns'][0])")
    resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"server\",\"chapter\":10,\"task\":\"fault-server-dns\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 800; echo; echo "$resp" | check_ok || fail "server-fault-dns $(echo "$resp" | head -c 800)"
    curl -fs -H "$AUTH" http://localhost:7071/api/glossary | grep -q 'DNS Resolution' || fail server-glossary
    python3 - <<'PYEOF' || fail server-counts
import json
subs=json.load(open('app-lab/subjects.json'))
s=[x for x in subs if x['id']=='server'][0]
assert len(s['chapters'])==10 and len(s['troubleshooting'])>=15
assert all(len(c['quiz'])==3 and all(q.get('explain') for q in c['quiz']) and c['pitfalls'] and c['cheat'] for c in s['chapters'])
print('server-counts-ok')
PYEOF
    # 验收真实性批：补跑此前未跑 Docker 任务 + 答案分布/state不泄题/复测未到期/测验锁定
    for t in "0 t0-probe" "0 t0-exec" "1 t1-probe" "1 t1-restart" "1 t1-logs" "2 t2-show" "2 t2-build" "3 t3-env" "3 t3-volume" "4 t4-port" "9 t9-logs" "11 t11-inspect"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$2")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":$1,\"task\":\"$2\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 600; echo; echo "$resp" | check_ok || fail "docker-task-$2 $(echo "$resp" | head -c 600)"
    done
    python3 - <<'PYEOF' || fail answer-distribution
import json,collections
subs=json.load(open('app-lab/subjects.json'))
for name,vals in [('quiz',[q['answer'] for s in subs for c in s['chapters'] for q in c['quiz']]),
                  ('pitfall',[p['answer'] for s in subs for c in s['chapters'] for p in c.get('pitfalls',[])]),
                  ('predict',[t['predict']['answer'] for s in subs for c in s['chapters'] for t in c['tasks'] if t.get('predict')])]:
    cnt=collections.Counter(vals); assert max(cnt.values())-min(cnt.values())<=3, (name,cnt)
print('answer-distribution-ok')
PYEOF
    curl -fs -H "$AUTH" http://localhost:7071/api/state > /tmp/state.json || fail state-leak-check
    python3 - <<'PYEOF' || fail state-no-answer-leak
import json
d=json.load(open('/tmp/state.json'))
bad=[]
def walk(x,path=''):
    if isinstance(x,dict):
        for k,v in x.items():
            if k in ('rubric','answer'): bad.append(path+'/'+k)
            walk(v,path+'/'+k)
    elif isinstance(x,list):
        for i,v in enumerate(x): walk(v,path+f'[{i}]')
walk(d['subjects'])
assert not bad, bad[:5]
print('state-no-answer-leak-ok')
PYEOF
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/review -H 'Content-Type: application/json' -d '{"node":"image-vs-container","answer":0}' | grep -q '"notDue":true' || fail review-not-due
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/quiz -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":2,"answers":[9,9,9]}' >/dev/null || fail quiz-first
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/quiz -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":2,"answers":[0,0,0]}' | grep -q '"locked":true' || fail quiz-locked
    # 内容批-1:讲练考对齐新任务真跑(FastAPI/PDO预处理/proxy_cache/MySQL锁/Redis五类型/Go slice-map)+改动任务复跑
    for t in "python 6 py6-t3-fastapi" "php 4 php4-t2-prepare" "nginx 4 ng4-t3-cache" "mysql 3 my3-t2-lock" "mysql 5 my5-t1" "mysql 4 my4-t1" "redis 1 rd1-t2-types" "redis 3 rd3-t1" "go 2 go2-t2-slice-map" "server 2 sv2-t1"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$3")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 600; echo; echo "$resp" | check_ok || fail "content1-task-$3 $(echo "$resp" | head -c 800)"
    done
    # 内容批-1:讲解全覆盖/节点可达/危险单点文案/AI事故口径/rubric自洽
    python3 - <<'PYEOF' || fail content1-content-checks
import json
subs=json.load(open('app-lab/subjects.json'))
assert all(q.get('explain') for s in subs for c in s['chapters'] for q in c['quiz']), 'quiz explain missing'
nodes={n['id'] for s in subs for c in s['chapters'] for n in c['nodes']}
tn={t['node'] for s in subs for c in s['chapters'] for t in c['tasks']}
print('nodes',len(nodes),'task-covered',len(nodes&tn),'reading-entry',len(nodes-tn))
blob=json.dumps(subs,ensure_ascii=False)
for must in ['opcache.validate_timestamps=1','不要直接 go mod tidy 接受新哈希','pipefail','Lua','docker 组≈宿主机 root','--single-transaction','SHOW REPLICA STATUS','PURGE BINARY LOGS','625kB/s','host-gateway','-servername','certbot.timer','proxy_cache','FOR UPDATE','研究披露','OWASP LLM05:2025','Redis 客户端库']:
    assert must in blob, must
for bad in ["'app'@'%' identified","grant select,insert,update,delete on lab.* to 'app'@'%'",'640KB/s','关 opcache.validate_timestamps=0 的设置']:
    assert bad not in blob, bad
ai=[s for s in subs if s['id']=='ai'][0]
for e in [e for c in ai['chapters'] for e in c.get('exercises',[])]+ai['reverseBank']:
    for r in e['rubric']:
        assert any(k.lower() in e['answer'].lower() for k in r['keywords']), (e['id'],r['label'])
print('content1-content-ok')
PYEOF
    # 内容批-1:节点阅读确认记账+覆盖未覆盖为0
    curl -fs -H "$AUTH" http://localhost:7071/api/state > /tmp/state.json || fail content1-state
    python3 - <<'PYEOF' || fail content1-node-coverage
import json
d=json.load(open('/tmp/state.json')); cov=d['nodeCoverage']
assert cov['uncovered']==[] and cov['taskCovered']+len(cov['readingEntry'])==cov['total'], cov
print('node-coverage-ok',cov['total'],cov['taskCovered'],len(cov['readingEntry']))
PYEOF
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/node/read -H 'Content-Type: application/json' -d '{"node":"port"}' | grep -q '"ledger":"seen"' || fail content1-node-read
    # 内容批-1:价格未配置不记0
    curl -fs -H "$AUTH" http://localhost:7071/api/ai/config > /tmp/aicfg.json || fail content1-ai-config
    python3 - <<'PYEOF' || fail content1-price-unconfigured
import json
d=json.load(open('/tmp/aicfg.json')); p=d['providers']
assert p['qwen']['priceIn'] is None and p['qwen']['priceConfigured'] is False
assert p['deepseek']['priceConfigured'] is True
print('price-unconfigured-ok')
PYEOF
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/chat -H 'Content-Type: application/json' -d '{"prompt":"hi"}' | grep -q '"costYuan":null' || fail content1-price-null-cost
    # 内容批-1:AI ai-seen复测可提交(未到期拒绝->到期显示->提交达标清零)
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/ai/seen -H 'Content-Type: application/json' -d '{"exercise":"ai8-e1"}' | check_ok || fail content1-ai-seen-mark
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/review -H 'Content-Type: application/json' -d '{"type":"ai-seen","exercise":"ai8-e1","text":"x"}' | grep -q '"notDue":true' || fail content1-ai-seen-notdue
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/import-state -H 'Content-Type: application/json' -d '{"state":{"ledger":{},"tasks":{},"aiSeen":{"ai8-e1":{"at":1,"retryAt":1}}}}' | check_ok || fail content1-ai-seen-seed
    curl -fs -H "$AUTH" http://localhost:7071/api/review | grep -q '"type":"ai-seen"' || fail content1-ai-seen-due-listed
    resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/review -H 'Content-Type: application/json' -d '{"type":"ai-seen","exercise":"ai8-e1","text":"角色：你是订单汇总执行者。步骤：第一步查询昨日订单统计，第二步生成报告发送，失败告警。约束：禁止编造，只能用给定数据。输出格式：严格JSON {date,total,by_status,report_url}。验收：检查字段齐全数值一致。"}'); echo "$resp" | head -c 600; echo; echo "$resp" | check_ok || fail "content1-ai-seen-submit $(echo "$resp" | head -c 600)"
    curl -fs -H "$AUTH" http://localhost:7071/api/review | grep -q 'ai-seen' && fail content1-ai-seen-not-cleared || true
    # 内容批-2:排错库逐条真命令(commands/verify模板重复率上限+条目数下限+字段完整)+文档同步断言
    python3 - <<'PYEOF2' || fail content2-ts-quality
import json,collections
subs=json.load(open('app-lab/subjects.json'))
ts=[t for s in subs for t in s['troubleshooting']]
assert len(subs)==10 and sum(len(s['chapters']) for s in subs)==68, 'subjects/chapters'
assert len(ts)>=165, len(ts)
for t in ts:
    for f in ('symptom','cause','fix','source','commands','verify'):
        assert t.get(f) and len(str(t[f]).strip())>=4, (f,t.get('symptom'))
    assert t.get('severity') in ('高','中','低'), t.get('symptom')
for field in ('commands','verify'):
    vals=[t[field].strip() for t in ts]
    c=collections.Counter(vals)
    dup=sum(n for n in c.values() if n>1)
    print(field,'unique',len(c),'/',len(vals),'dup',dup)
    assert dup<=4, (field,c.most_common(2))  # 模板重复率上限:重复条目<=4
    assert not any('按解法操作后复现原症状' in v for v in vals), field
sym=[t['symptom'] for t in ts]
assert len(set(sym))==len(sym), 'duplicate symptom'
print('content2-ts-ok',len(ts))
PYEOF2
    for f in README.md app-lab/README.md docs/启动与使用.md app-lab/docs/启动与使用.md docs/技术方案.md app-lab/docs/技术方案.md; do
      for kw in 7071 8000 8001 8080 5000 18080 18081 18082 127.0.0.1 docker-lab-data; do
        grep -q "$kw" "$f" || fail "content2-doc-$f-$kw"
      done
    done
    for kw in '十一科' '74 章' '240' '条排错案例' 'PowerShell' '${PWD}' '%cd%' 'down -v' '先停' 'docker volume ls' 'docker system df' '未配置' '每百万 token' '导出进度' '停止案例'; do
      grep -qF "$kw" docs/启动与使用.md || fail "content2-doc-start-$kw"
      grep -qF "$kw" app-lab/docs/启动与使用.md || fail "content2-doc-app-start-$kw"
    done
    grep -q '待核实' app-lab/models.json || fail content2-models-pending
    python3 - <<'PYEOF2' || fail content2-models-glossary
import json,collections
m=json.load(open('app-lab/models.json')); assert m['updated'] and len(m['models'])>=48
bare=[x['model'] for x in m['models'] if x['price'].strip().startswith(('$','¥')) and '/' in x['price']]
assert not bare, bare  # 价格必须写清输入/输出顺序
by=collections.defaultdict(list)
for x in m['models']: by[x['model']].append(x)
for name,xs in by.items():
    if len(xs)>1: assert all('跨分类' in x['strength'] for x in xs), name
g={t['zh']:t for t in json.load(open('app-lab/glossary.json'))['terms']}
assert '输入 token' in g['Token']['desc'] and '输出 token' in g['Token']['desc']
assert '不完全等同' in g['函数调用']['desc']
assert 'Embedding 是' in g['向量']['desc']
assert '应用层' in g['RAG']['desc']
assert '直接注入' in g['提示注入']['desc'] and '间接注入' in g['提示注入']['desc']
assert '不是编排的同义词' in g['编排']['desc']
print('content2-models-glossary-ok')
PYEOF2
    # 体验批:医生指引/任务状态/日志/残留清理/前端防抖与错误恢复
    curl -fs -H "$AUTH" http://localhost:7071/api/doctor | grep -q '"hint"' || fail exp-doctor-hint
    curl -fs -H "$AUTH" http://localhost:7071/api/job | grep -q '"job"' || fail exp-job
    curl -fs -H "$AUTH" http://localhost:7071/api/logs | grep -q '"lines"' || fail exp-logs
    curl -fs -H "$AUTH" http://localhost:7071/api/resources | grep -q 'docker-lab-data' || fail exp-resources
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/cleanup -H 'Content-Type: application/json' -d '{}' | check_not_ok || fail exp-cleanup-confirm
    for kw in debounceSearch copyCmd busyTimer renderChapterList 'CUR=0' '还有第' '刷新重试' showResources showLogs; do
      grep -q "$kw" app-lab/public/index.html || fail "exp-front-$kw"
    done
    # Laravel 案例经实验室 API 真跑（先停 fastapi 腾 8000 端口）
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"stop"}' >/dev/null || true
    for t in "5 t5-start" "5 t5-probe"; do
      set -- $t
      ans=$(python3 -c "import json,sys; subs=json.load(open('app-lab/subjects.json')); t=[t for s in subs for c in s['chapters'] for t in c['tasks'] if t['id']==sys.argv[1]][0]; print(t.get('predict',{}).get('answer',0))" "$2")
      resp=$(curl -fs -H "$AUTH" -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":$1,\"task\":\"$2\",\"predictAnswer\":$ans}"); echo "$resp" | head -c 600; echo; echo "$resp" | check_ok || fail "docker-task-$2 $(echo "$resp" | head -c 600)"
    done
    curl -fs -H "$AUTH" -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"stop"}' >/dev/null || true
    (cd app-lab && docker compose down -v) || true
    ;;
  laravel)
    git clone -q https://github.com/Sonish2319/url-shortner.git app && git -C app checkout -q 13a8c6e || fail clone
    cp -r cases/laravel/* app/
    export APP_KEY="base64:$(openssl rand -base64 32)" DB_PASSWORD=$(openssl rand -hex 18) DB_ROOT_PASSWORD=$(openssl rand -hex 18)
    (cd app && docker compose up -d --build) || fail build-up
    ok=0; for i in $(seq 1 20); do (cd app && docker compose exec -T app php artisan migrate --force) && { ok=1; break; }; sleep 5; done; [ "$ok" = 1 ] || fail migrate
    code=$(curl -s -H 'Accept: application/json' -o /tmp/resp.txt -w '%{http_code}' http://localhost:8000/api/me)
    echo "::notice title=laravel-assert::GET /api/me -> $code $(head -c 300 /tmp/resp.txt)"
    [ "$code" = "401" ] || fail "assert-me-$code"
    (cd app && docker compose down -v) || true
    rm -rf app && cp -r cases/wordpress app
    export DB_PASSWORD=ci-wp-123 DB_ROOT_PASSWORD=ci-root-123
    (cd app && docker compose up -d) || fail wordpress-up
    code=000; for i in $(seq 1 40); do code=$(curl -sL -o /tmp/resp.txt -w '%{http_code}' http://localhost:8081/); code=${code:-000}; { [ "$code" = "200" ] && grep -qi wordpress /tmp/resp.txt && ! grep -qi 'Error establishing a database connection' /tmp/resp.txt && grep -qiE 'wp-admin/install|wp-content|install\.php' /tmp/resp.txt; } && break; sleep 3; done
    echo "::notice title=wordpress-assert::GET / -> $code"
    { [ "$code" = "200" ] && grep -qi wordpress /tmp/resp.txt && ! grep -qi 'Error establishing a database connection' /tmp/resp.txt && grep -qiE 'wp-admin/install|wp-content|install\.php' /tmp/resp.txt; } || fail "assert-wordpress-$code"
    ;;
  thinkphp)
    git clone -q https://github.com/fastadminnet/fastadmin.git app && git -C app checkout -q 58f1e1e || fail clone
    cp -r cases/thinkphp/* app/
    export DB_PASSWORD=$(openssl rand -hex 18) DB_ROOT_PASSWORD=$(openssl rand -hex 18)
    (cd app && docker compose up -d --build) || fail build-up
    code=000; for i in $(seq 1 30); do code=$(curl -sL -o /tmp/resp.txt -w '%{http_code}' http://localhost:8001/); code=${code:-000}; { [ "$code" = "200" ] && grep -qiE 'fastadmin|安装' /tmp/resp.txt && ! grep -qiE 'Fatal error|Parse error|SQLSTATE' /tmp/resp.txt; } && break; sleep 2; done
    echo "::notice title=thinkphp-assert::GET / -> $code $(head -c 300 /tmp/resp.txt)"
    { [ "$code" = "200" ] && grep -qiE 'fastadmin|安装' /tmp/resp.txt && ! grep -qiE 'Fatal error|Parse error|SQLSTATE' /tmp/resp.txt; } || fail "assert-home-$code"
    (cd app && docker compose down -v) || true
    rm -rf app && cp -r cases/express app
    (cd app && docker compose up -d --build) || fail express-up
    ok=0; for i in $(seq 1 30); do curl -fs http://localhost:8082/health >/dev/null && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail express-health
    curl -fs http://localhost:8082/api/orders | grep -q '"orders"' || fail express-orders
    (cd app && docker compose down -v) || true
    rm -rf app && cp -r cases/static app
    (cd app && docker compose up -d --build) || fail static-up
    ok=0; for i in $(seq 1 30); do curl -fks https://localhost:8443/ | grep -q HTTPS && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail static-https
    loc=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' http://localhost:8083/)
    [ "$loc" = "301 https://localhost:8443/" ] || fail "static-redirect-$loc"
    ;;
  wordpress)
    cp -r cases/wordpress app
    export DB_PASSWORD=ci-wp-123 DB_ROOT_PASSWORD=ci-root-123
    (cd app && docker compose up -d) || fail build-up
    code=000; for i in $(seq 1 40); do code=$(curl -sL -o /tmp/resp.txt -w '%{http_code}' http://localhost:8081/); code=${code:-000}; { [ "$code" = "200" ] && grep -qi wordpress /tmp/resp.txt && ! grep -qi 'Error establishing a database connection' /tmp/resp.txt && grep -qiE 'wp-admin/install|wp-content|install\.php' /tmp/resp.txt; } && break; sleep 3; done
    echo "::notice title=wordpress-assert::GET / -> $code"
    { [ "$code" = "200" ] && grep -qi wordpress /tmp/resp.txt && ! grep -qi 'Error establishing a database connection' /tmp/resp.txt && grep -qiE 'wp-admin/install|wp-content|install\.php' /tmp/resp.txt; } || fail "assert-wordpress-$code"
    ;;
  express)
    cp -r cases/express app
    (cd app && docker compose up -d --build) || fail build-up
    ok=0; for i in $(seq 1 30); do curl -fs http://localhost:8082/health >/dev/null && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail express-health
    curl -fs http://localhost:8082/api/orders | grep -q '"orders"' || fail express-orders
    ;;
  static)
    cp -r cases/static app
    (cd app && docker compose up -d --build) || fail build-up
    ok=0; for i in $(seq 1 30); do curl -fks https://localhost:8443/ | grep -q HTTPS && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail static-https
    loc=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' http://localhost:8083/)
    [ "$loc" = "301 https://localhost:8443/" ] || fail "static-redirect-$loc"
    ;;
esac
(cd app && docker compose down -v) || true
echo "::notice title=case-$case_name::PASSED"
