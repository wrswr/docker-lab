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
    ;;
  laravel)
    git clone -q https://github.com/Sonish2319/url-shortner.git app && git -C app checkout -q 13a8c6e || fail clone
    cp -r cases/laravel/* app/
    export APP_KEY='base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' DB_PASSWORD=ci-test-password DB_ROOT_PASSWORD=ci-root-password
    (cd app && docker compose up -d --build) || fail build-up
    (cd app && docker compose exec -T app php artisan migrate --force) || fail migrate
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
