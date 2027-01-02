# 本地真跑验收六个案例（Windows PowerShell，在仓库根目录执行）
# 前提：Docker Desktop 已启动。逐个案例 up -> 探活断言 -> down -v，打印 PASS/FAIL 汇总。
# 用法：powershell -ExecutionPolicy Bypass -File .\verify-cases.ps1
$ErrorActionPreference = 'Continue'
$results = @()

function Wait-Http($url, $codes, $tries = 40) {
  for ($i = 0; $i -lt $tries; $i++) {
    try {
      $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 5 -MaximumRedirection 0 -ErrorAction SilentlyContinue
      if ($codes -contains [int]$r.StatusCode) { return [int]$r.StatusCode }
    } catch {
      if ($_.Exception.Response -and ($codes -contains [int]$_.Exception.Response.StatusCode)) {
        return [int]$_.Exception.Response.StatusCode
      }
    }
    Start-Sleep -Seconds 3
  }
  return 0
}

function Run-Case($name, $dir, $setup, $check) {
  Write-Host "`n=== $name ===" -ForegroundColor Cyan
  Push-Location $dir
  try {
    if ($setup) { & $setup }
    docker compose up -d --build
    $ok = & $check
    docker compose ps
    if (-not $ok) { docker compose logs --tail=60 }
    $results += [pscustomobject]@{ Case = $name; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }) }
  } finally {
    docker compose down -v | Out-Null
    Pop-Location
  }
}

# 本地案例直接跑 cases/ 下编排；外部案例需先克隆原仓库再覆盖教学编排
function Clone-Case($name, $repo, $commit) {
  $tmp = Join-Path $env:TEMP "docker-lab-case-$name"
  if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
  git clone -q $repo $tmp
  git -C $tmp checkout -q $commit
  Copy-Item -Recurse -Force "cases\$name\*" $tmp
  return $tmp
}

$env:POSTGRES_PASSWORD = 'local-verify-pg-123'
$env:JWT_SECRET = 'local-verify-jwt-1234567890'
Run-Case 'fastapi' (Clone-Case 'fastapi' 'https://github.com/Godde3s/taskflow-api.git' '3d0d741') $null {
  (Wait-Http 'http://127.0.0.1:8000/health' @(200)) -eq 200
}

$env:APP_KEY = 'base64:' + [Convert]::ToBase64String((1..32 | ForEach-Object { Get-Random -Maximum 256 }))
$env:DB_PASSWORD = 'local-verify-db-123'
$env:DB_ROOT_PASSWORD = 'local-verify-root-123'
Run-Case 'laravel' (Clone-Case 'laravel' 'https://github.com/Sonish2319/url-shortner.git' '13a8c6e') $null {
  for ($i = 0; $i -lt 20; $i++) {
    docker compose exec -T app php artisan migrate --force
    if ($LASTEXITCODE -eq 0) { break }
    Start-Sleep -Seconds 5
  }
  (Wait-Http 'http://127.0.0.1:8000/api/me' @(401)) -eq 401
}

Run-Case 'thinkphp' (Clone-Case 'thinkphp' 'https://github.com/fastadminnet/fastadmin.git' '58f1e1e') $null {
  (Wait-Http 'http://127.0.0.1:8001/' @(200, 302)) -ne 0
}

Run-Case 'wordpress' 'cases\wordpress' $null {
  (Wait-Http 'http://127.0.0.1:8081/' @(200, 302)) -ne 0
}

Run-Case 'express' 'cases\express' $null {
  ((Wait-Http 'http://127.0.0.1:8082/health' @(200)) -eq 200) -and
  ((Invoke-WebRequest 'http://127.0.0.1:8082/api/orders' -UseBasicParsing).Content -match 'orders')
}

Run-Case 'static' 'cases\static' $null {
  # 自签名证书：curl.exe -k 跳过证书校验
  $https = curl.exe -ks https://127.0.0.1:8443/
  $code = curl.exe -s -o NUL -w '%{http_code}' http://127.0.0.1:8083/
  ($https -match 'HTTPS') -and ($code -eq '301')
}

Write-Host "`n===== 汇总 =====" -ForegroundColor Cyan
$results | Format-Table -AutoSize
if ($results.Result -contains 'FAIL') { exit 1 }
