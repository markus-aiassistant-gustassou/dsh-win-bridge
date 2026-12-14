# DSH - vigia administrativo
# Roda no logon como administrador. So executa comandos-admin com aprovacao no chat.
$ErrorActionPreference = 'Continue'
$root = Join-Path $env:USERPROFILE 'DSH'
$in = Join-Path $root 'comandos-admin'
$out = Join-Path $root 'resultados'
$done = Join-Path $root 'executados'
$rejeitados = Join-Path $root 'rejeitados'
$expirados = Join-Path $root 'expirados'
$configPath = Join-Path $root 'dsh-watch-admin.config.json'
$stop = Join-Path $root 'parar-vigia-admin.txt'
$log = Join-Path $root 'dsh-watch-admin.log'
New-Item -ItemType Directory -Force -Path $in,$out,$done,$rejeitados,$expirados | Out-Null
if ((Test-Path $log) -and ((Get-Item $log).Length -gt 1MB)) { Move-Item $log "$log.1" -Force }
function Log($m) {
  $linha = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m
  Add-Content -Path $log -Value $linha -Encoding utf8
  Write-Host $linha
}
function WriteResult($id, $exit, $stdout, $stderr, $erro) {
  $r = [ordered]@{
    id = $id
    exit = $exit
    timeout = $false
    started = (Get-Date).ToString('o')
    finished = (Get-Date).ToString('o')
    stdout = [string]$stdout
    stderr = [string]$stderr
    erro = [string]$erro
  } | ConvertTo-Json -Depth 5
  [System.IO.File]::WriteAllText((Join-Path $out "$id.json"), $r, (New-Object System.Text.UTF8Encoding($false)))
}
if (-not (Test-Path $configPath)) { Log 'ERRO: config dsh-watch-admin.config.json ausente'; exit 1 }
$cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
$auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($cfg.proxyUser):$($cfg.proxyPassword)"))
$proxyUrl = $cfg.proxyUrl
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal -ArgumentList $identity
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Log "=== vigia admin iniciado; usuario=$env:USERNAME admin=$isAdmin ==="
while (-not (Test-Path $stop)) {
  $f = Get-ChildItem -LiteralPath $in -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -First 1
  if (-not $f) { Start-Sleep -Seconds 2; continue }
  $s1 = (Get-Item -LiteralPath $f.FullName).Length
  Start-Sleep -Milliseconds 600
  $s2 = (Get-Item -LiteralPath $f.FullName).Length
  if ($s1 -ne $s2) { continue }
  $head = Get-Content -LiteralPath $f.FullName -TotalCount 12 -ErrorAction SilentlyContinue
  $id = $null
  $approvalId = $null
  $sessionId = $null
  $created = $null
  foreach ($line in $head) {
    if ($line -match '^# DSH-WIN-ADMIN ([0-9a-f]{12})$') { $id = $Matches[1] }
    elseif ($line -match '^# DSH-APPROVAL (.+)$') { $approvalId = $Matches[1] }
    elseif ($line -match '^# DSH-SESSION (.+)$') { $sessionId = $Matches[1] }
    elseif ($line -match '^# DSH-CREATED (.+)$') { $created = $Matches[1] }
  }
  if (-not $id -or -not $approvalId -or -not $sessionId) {
    Log "ignorado sem cabecalho: $($f.Name)"
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $rejeitados $f.Name) -Force -ErrorAction SilentlyContinue
    continue
  }
  $createdTime = [datetime]::MinValue
  [void][datetime]::TryParse($created, [ref]$createdTime)
  if ($createdTime -ne [datetime]::MinValue -and ((Get-Date) - $createdTime).TotalMinutes -gt 10) {
    WriteResult $id -1 '' 'pedido expirado' 'expirado'
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $expirados $f.Name) -Force -ErrorAction SilentlyContinue
    Log "expirado $id"
    continue
  }
  $uri = "$proxyUrl/api/win-admin/approval?sessionId=$([uri]::EscapeDataString($sessionId))&approvalId=$([uri]::EscapeDataString($approvalId))"
  try {
    $resp = Invoke-RestMethod -Uri $uri -Headers @{ Authorization = $auth } -TimeoutSec 20 -ErrorAction Stop
    $decided = @($resp.decided | Where-Object { $_.data.id -eq $approvalId -and $_.data.outcome -eq 'allowed-once' })
    if ($decided.Count -eq 0) {
      WriteResult $id -1 '' 'aprovacao ausente, negada ou expirada' 'rejeitado'
      Move-Item -LiteralPath $f.FullName -Destination (Join-Path $rejeitados $f.Name) -Force -ErrorAction SilentlyContinue
      Log "rejeitado $id"
      continue
    }
  } catch {
    WriteResult $id -1 '' "nao consegui consultar a aprovacao: $($_.Exception.Message)" 'erro'
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $rejeitados $f.Name) -Force -ErrorAction SilentlyContinue
    Log "erro aprovacao $id : $($_.Exception.Message)"
    continue
  }
  Log "aprovado $id; executando"
  $stdout = Join-Path $out "$id.stdout.txt"
  $stderr = Join-Path $out "$id.stderr.txt"
  try {
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',$f.FullName) -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr -WindowStyle Hidden
    $finished = $p.WaitForExit(600000)
    $timedOut = -not $finished
    if ($timedOut) { try { $p.Kill() } catch {} }
    $exit = if ($finished -and $null -ne $p.ExitCode) { $p.ExitCode } elseif ($timedOut) { -1 } else { 0 }
    Start-Sleep -Milliseconds 200
    $outText = if (Test-Path $stdout) { Get-Content -LiteralPath $stdout -Raw -ErrorAction SilentlyContinue } else { '' }
    $errText = if (Test-Path $stderr) { Get-Content -LiteralPath $stderr -Raw -ErrorAction SilentlyContinue } else { '' }
    if ($null -eq $outText) { $outText = '' }
    if ($null -eq $errText) { $errText = '' }
    $verb = if ($timedOut) { 'timeout' } else { 'ok' }
    $r = [ordered]@{
      id = $id
      exit = $exit
      timeout = $timedOut
      started = (Get-Date).ToString('o')
      finished = (Get-Date).ToString('o')
      stdout = [string]$outText
      stderr = [string]$errText
    } | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText((Join-Path $out "$id.json"), $r, (New-Object System.Text.UTF8Encoding($false)))
    Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
    Log "terminado $id exit=$exit $verb"
  } catch {
    $msg = $_.Exception.Message
    WriteResult $id -1 '' $msg 'erro'
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $rejeitados $f.Name) -Force -ErrorAction SilentlyContinue
    Log "erro execucao $id : $msg"
  }
}
Log '=== vigia admin encerrado ==='
