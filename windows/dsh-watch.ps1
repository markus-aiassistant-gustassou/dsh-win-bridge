# DSH - vigia de comandos do Windows
# Roda no logon como administrador. Le comandos\*.ps1 e grava resultados\<id>.json.
$ErrorActionPreference = 'Continue'
$root = Join-Path $env:USERPROFILE 'DSH'
$in = Join-Path $root 'comandos'
$out = Join-Path $root 'resultados'
$done = Join-Path $root 'executados'
$ignorados = Join-Path $done 'ignorados'
$stop = Join-Path $root 'parar-vigia.txt'
$log = Join-Path $root 'dsh-watch.log'
New-Item -ItemType Directory -Force -Path $in,$out,$done,$ignorados | Out-Null
if ((Test-Path $log) -and ((Get-Item $log).Length -gt 1MB)) { Move-Item $log "$log.1" -Force }
function Log($m) {
  $linha = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m
  Add-Content -Path $log -Value $linha -Encoding utf8
  Write-Host $linha
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal -ArgumentList $identity
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Log "=== vigia iniciado; usuario=$env:USERNAME admin=$isAdmin ==="
Log "pasta=$root"
while (-not (Test-Path $stop)) {
  $f = Get-ChildItem -LiteralPath $in -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -First 1
  if (-not $f) { Start-Sleep -Seconds 2; continue }
  $first = Get-Content -LiteralPath $f.FullName -TotalCount 1 -ErrorAction SilentlyContinue
  if ($first -match '^# DSH-WIN-EXEC ([0-9a-f]{12})$') {
    $id = $Matches[1]
  } else {
    Log "ignorado (sem cabecalho): $($f.Name)"
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $ignorados $f.Name) -Force -ErrorAction SilentlyContinue
    continue
  }
  if (Test-Path (Join-Path $out "$id.json")) {
    Log "ignorado (resultado ja existe): $id"
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
    continue
  }
  $s1 = (Get-Item -LiteralPath $f.FullName).Length
  Start-Sleep -Milliseconds 800
  $s2 = (Get-Item -LiteralPath $f.FullName).Length
  if ($s1 -ne $s2) { continue }
  Log "executando $id ($($f.Name), $($s2) bytes)"
  $stdout = Join-Path $out "$id.stdout.txt"
  $stderr = Join-Path $out "$id.stderr.txt"
  $started = (Get-Date).ToString('o')
  try {
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',$f.FullName) -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr -WindowStyle Hidden
    $finished = $p.WaitForExit(600000)
    $timedOut = -not $finished
    if ($timedOut) { try { $p.Kill() } catch {} }
    $exit = if ($finished) { $p.ExitCode } else { -1 }
    Start-Sleep -Milliseconds 200
    $outText = if (Test-Path $stdout) { Get-Content -LiteralPath $stdout -Raw -ErrorAction SilentlyContinue } else { '' }
    $errText = if (Test-Path $stderr) { Get-Content -LiteralPath $stderr -Raw -ErrorAction SilentlyContinue } else { '' }
    if ($null -eq $outText) { $outText = '' }
    if ($null -eq $errText) { $errText = '' }
    $result = [ordered]@{
      id = $id
      exit = $exit
      timeout = $timedOut
      started = $started
      finished = (Get-Date).ToString('o')
      stdout = [string]$outText
      stderr = [string]$errText
    } | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText((Join-Path $out "$id.json"), $result, (New-Object System.Text.UTF8Encoding($false)))
    Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
    Log "terminado $id exit=$exit timeout=$timedOut"
  } catch {
    $erro = $_.Exception.Message
    Log "ERRO $id : $erro"
    $result = [ordered]@{
      id = $id
      exit = -2
      timeout = $false
      started = $started
      finished = (Get-Date).ToString('o')
      stdout = ''
      stderr = [string]$erro
    } | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText((Join-Path $out "$id.json"), $result, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
  }
}
Log '=== vigia encerrado ==='
