#!/usr/bin/env bash
set -u
case_name="$1"
fail() {
  echo "::error title=case-$case_name::$1"
  if [ -d app ]; then
    (cd app && docker compose ps -a; docker compose logs --tail=120) > /tmp/case.log 2>&1 || true
    tail -c 6000 /tmp/case.log | sed 's/%/%25/g; s/\r/%0D/g' | awk 'BEGIN{printf "::error title=logs-%s::", "'"$case_name"'"} {printf "%s%%0A", $0} END{print ""}'
  fi
  exit 1
}
case "$case_name" in
  fastapi)
    git clone -q https://github.com/Godde3s/taskflow-api.git app && git -C app checkout -q 3d0d741 || fail clone
    cp -r cases/fastapi/* app/
    export POSTGRES_PASSWORD=ci-test-password JWT_SECRET=ci-test-secret-at-least-32-chars-long
    (cd app && docker compose up -d --build) || fail build-up
    ok=0; for i in $(seq 1 30); do curl -fs http://localhost:8000/health >/dev/null && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail health
    curl -fs -o /dev/null http://localhost:8000/docs || fail docs

    (cd app && docker compose down -v) || true
    # 阶段1：实验室 App 自身验证（构建 agent、启动、经 API 拉起案例并断言）
    (cd app-lab && docker compose up -d --build) || fail lab-up
    ok=0; for i in $(seq 1 30); do curl -fs http://localhost:7071/api/state >/dev/null && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail lab-state
    curl -fs http://localhost:7071/api/doctor | grep -q '"docker":"' || fail lab-doctor
    curl -fs -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"start"}' | grep -q '"ok":true' || fail lab-case-start
    ok=0; for i in $(seq 1 30); do curl -fs -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"probe"}' | grep -q '"ok":true' && { ok=1; break; }; sleep 2; done
    [ "$ok" = 1 ] || fail lab-probe

    # 全章节任务抽验：DNS/数据库/缓存/网关/仓库/小测试
    for t in "4 t4-dns" "6 t6-pg" "6 t6-redis" "7 t7-gateway" "8 t8-fault" "9 t9-stats" "10 t10-registry"; do
      set -- $t
      curl -fs -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"docker\",\"chapter\":$1,\"task\":\"$2\"}" | grep -q '"ok":true' || fail "lab-task-$2"
    done
    curl -fs http://localhost:7071/api/state | grep -q '"id":12' || fail lab-chapters

    for t in "python 1 py1-t1" "php 1 php1-t1" "go 1 go1-t1" "nginx 1 ng1-t1" "mysql 1 my1-t1" "redis 1 rd1-t1" "shell 1 sh1-t1"; do
      set -- $t
      curl -fs -X POST http://localhost:7071/api/task -H 'Content-Type: application/json' -d "{\"subject\":\"$1\",\"chapter\":$2,\"task\":\"$3\"}" | grep -q '"ok":true' || fail "lab-task-$3"
    done
    curl -fs -X POST http://localhost:7071/api/case -H 'Content-Type: application/json' -d '{"subject":"docker","chapter":1,"action":"stop"}' >/dev/null || true
    (cd app-lab && docker compose down -v) || true
    ;;
  laravel)
    git clone -q https://github.com/Sonish2319/url-shortner.git app && git -C app checkout -q 13a8c6e || fail clone
    cp -r cases/laravel/* app/
    export APP_KEY='base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' DB_PASSWORD=ci-test-password DB_ROOT_PASSWORD=ci-root-password
    (cd app && docker compose up -d --build) || fail build-up
    ok=0; for i in $(seq 1 20); do (cd app && docker compose exec -T app php artisan migrate --force) && { ok=1; break; }; sleep 5; done; [ "$ok" = 1 ] || fail migrate
    code=$(curl -s -H 'Accept: application/json' -o /tmp/resp.txt -w '%{http_code}' http://localhost:8000/api/me)
    echo "::notice title=laravel-assert::GET /api/me -> $code $(head -c 300 /tmp/resp.txt)"
    [ "$code" = "401" ] || fail "assert-me-$code"
    ;;
  thinkphp)
    git clone -q https://github.com/fastadminnet/fastadmin.git app && git -C app checkout -q 58f1e1e || fail clone
    cp -r cases/thinkphp/* app/
    export DB_PASSWORD=ci-test-password DB_ROOT_PASSWORD=ci-root-password
    (cd app && docker compose up -d --build) || fail build-up
    code=000; for i in $(seq 1 30); do code=$(curl -s -o /tmp/resp.txt -w '%{http_code}' http://localhost:8001/); code=${code:-000}; [ "$code" != "000" ] && [ "$code" != "502" ] && break; sleep 2; done
    echo "::notice title=thinkphp-assert::GET / -> $code $(head -c 300 /tmp/resp.txt)"
    [ "$code" != "000" ] && [ "$code" != "502" ] || fail "assert-home-$code"
    ;;
esac
(cd app && docker compose down -v) || true
echo "::notice title=case-$case_name::PASSED"
