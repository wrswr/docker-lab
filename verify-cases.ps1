# 本地真跑验收六个案例（Windows PowerShell，在仓库根目录执行）
# 前提：Docker Desktop 已启动。逐个案例 up -> 探活断言 -> down -v，打印 PASS/FAIL 汇总。
# 用法：powershell -ExecutionPolicy Bypass -File .\verify-cases.ps1
# 安全：本地三案例用独立项目名 docker-lab-verify-*，down -v 只删验收项目自己的卷，
#       不碰你手动跑案例时的数据；外部三案例在临时目录克隆运行，同样不碰仓库。
$ErrorActionPreference = 'Continue'
$script:results = @()

# ---- 前置检查：目录 / docker / git / curl.exe，缺了直接说清，不空转 ----
if (-not (Test-Path 'cases') -or -not (Test-Path 'verify-cases.ps1')) {
  Write-Host '请在 docker-lab 仓库根目录运行本脚本（当前目录找不到 cases/）。' -ForegroundColor Red
  exit 2
}
foreach ($cmd in 'docker', 'git', 'curl.exe') {
  if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
    Write-Host "找不到 $cmd，请先安装并确保在 PATH 里。" -ForegroundColor Red
    exit 2
  }
}
docker info *> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host 'Docker 没连通：先启动 Docker Desktop，等它变绿再跑。' -ForegroundColor Red
  exit 2
}
Write-Host '警告：验收结束会对验收项目执行 down -v（删验收卷）。本地三案例已用独立项目名，不会删你手动跑案例的数据。' -ForegroundColor Yellow

function Get-HttpCode($url) {
  $code = curl.exe -s -o NUL -w '%{http_code}' --max-time 5 $url
  if ($code -match '^\d{3}$') { return [int]$code }
  return 0
}
function Wait-Http($url, $codes, $tries = 40) {
  for ($i = 0; $i -lt $tries; $i++) {
    $code = Get-HttpCode $url
    if ($codes -contains $code) { return $code }
    Start-Sleep -Seconds 3
  }
  return 0
}

function Run-Case($name, $dirScript, $project, $envVars, $check) {
  Write-Host "`n=== $name（项目 $project）===" -ForegroundColor Cyan
  $ok = $false; $pushed = $false
  # 环境变量每案例隔离：先存旧值，设本案例的，结束恢复，不串扰
  $saved = @{}
  foreach ($k in $envVars.Keys) {
    $saved[$k] = [Environment]::GetEnvironmentVariable($k)
    [Environment]::SetEnvironmentVariable($k, $envVars[$k])
  }
  try {
    $dir = & $dirScript
    if (-not (Test-Path $dir)) { throw "案例目录不存在：$dir" }
    Push-Location $dir -ErrorAction Stop; $pushed = $true
    docker compose -p $project up -d --build | Out-Host
    if ($LASTEXITCODE -ne 0) {
      Write-Host "$name 启动失败（docker compose up 退出码 $LASTEXITCODE），看上面输出定位。" -ForegroundColor Red
    } else {
      $out = @(& $check $project)
      $ok = [bool]($out[-1])
    }
    docker compose -p $project ps | Out-Host
    if (-not $ok) { docker compose -p $project logs --tail=60 | Out-Host }
  } catch {
    Write-Host "$name 验收异常：$($_.Exception.Message)（记 FAIL，继续其余案例）" -ForegroundColor Red
    $ok = $false
  } finally {
    if ($pushed) {
      docker compose -p $project down -v | Out-Host
      Pop-Location
    }
    foreach ($k in $envVars.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
  }
  $script:results += [pscustomobject]@{ Case = $name; Result = $(if ($ok) { 'PASS' } else { 'FAIL' }) }
}

function Clone-Case($name, $repo, $commit) {
  $tmp = Join-Path $env:TEMP "docker-lab-verify-$name"
  if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp -ErrorAction Stop }
  git clone -q $repo $tmp | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "克隆 $repo 失败（退出码 $LASTEXITCODE）" }
  git -C $tmp checkout -q $commit | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "checkout $commit 失败（退出码 $LASTEXITCODE）" }
  Copy-Item -Recurse -Force "cases\$name\*" $tmp -ErrorAction Stop
  return $tmp
}

Run-Case 'fastapi' { Clone-Case 'fastapi' 'https://github.com/Godde3s/taskflow-api.git' '3d0d741' } 'docker-lab-verify-fastapi' @{ POSTGRES_PASSWORD='local-verify-pg-123'; JWT_SECRET='local-verify-jwt-1234567890' } {
  (Wait-Http 'http://127.0.0.1:8000/health' @(200)) -eq 200
}

Run-Case 'laravel' { Clone-Case 'laravel' 'https://github.com/Sonish2319/url-shortner.git' '13a8c6e' } 'docker-lab-verify-laravel' @{ APP_KEY=('base64:' + [Convert]::ToBase64String((1..32 | ForEach-Object { Get-Random -Maximum 256 }))); DB_PASSWORD='local-verify-db-123'; DB_ROOT_PASSWORD='local-verify-root-123' } {
  param($project)
  $migrated = $false
  for ($i = 0; $i -lt 20; $i++) {
    docker compose -p $project exec -T app php artisan migrate --force | Out-Host
    if ($LASTEXITCODE -eq 0) { $migrated = $true; break }
    Start-Sleep -Seconds 5
  }
  $migrated -and ((Wait-Http 'http://127.0.0.1:8000/api/me' @(401)) -eq 401)
}

Run-Case 'thinkphp' { Clone-Case 'thinkphp' 'https://github.com/fastadminnet/fastadmin.git' '58f1e1e' } 'docker-lab-verify-thinkphp' @{ DB_PASSWORD='local-verify-db-123'; DB_ROOT_PASSWORD='local-verify-root-123' } {
  $ok = $false
  for ($i = 0; $i -lt 30; $i++) {
    $body = curl.exe -sL --max-time 5 'http://127.0.0.1:8001/'
    if (($body -match 'FastAdmin|安装') -and ($body -notmatch 'Fatal error|Parse error|SQLSTATE')) { $ok = $true; break }
    Start-Sleep -Seconds 2
  }
  $ok
}

Run-Case 'wordpress' { 'cases\wordpress' } 'docker-lab-verify-wordpress' @{ DB_PASSWORD='local-verify-db-123'; DB_ROOT_PASSWORD='local-verify-root-123' } {
  $ok = $false
  for ($i = 0; $i -lt 40; $i++) {
    $body = curl.exe -sL --max-time 5 'http://127.0.0.1:8081/'
    if (($body -match 'WordPress') -and ($body -match 'wp-admin/install|wp-content|install\.php') -and ($body -notmatch 'Error establishing a database connection')) { $ok = $true; break }
    Start-Sleep -Seconds 3
  }
  $ok
}

Run-Case 'express' { 'cases\express' } 'docker-lab-verify-express' @{} {
  $healthy = (Wait-Http 'http://127.0.0.1:8082/health' @(200)) -eq 200
  $orders = curl.exe -s --max-time 5 'http://127.0.0.1:8082/api/orders'
  $healthy -and ($orders -match '"orders"')
}

Run-Case 'static' { 'cases\static' } 'docker-lab-verify-static' @{} {
  $httpsOk = $false
  for ($i = 0; $i -lt 30; $i++) {
    $body = curl.exe -ks --max-time 5 'https://127.0.0.1:8443/'
    if ($body -match 'HTTPS') { $httpsOk = $true; break }
    Start-Sleep -Seconds 2
  }
  $loc = curl.exe -s -o NUL -w '%{http_code} %{redirect_url}' --max-time 5 'http://127.0.0.1:8083/'
  $httpsOk -and ($loc -eq '301 https://127.0.0.1:8443/')
}

Write-Host "`n===== 汇总 =====" -ForegroundColor Cyan
$script:results | Format-Table -AutoSize
if ($script:results.Result -contains 'FAIL') { exit 1 }
exit 0
