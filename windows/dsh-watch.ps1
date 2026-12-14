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
# Lista de bloqueio: comandos irreversiveis ou que derrubam a maquina.
# A trava reduz acidente e injecao simples; nao substitui revisao humana.
$bloqueios = @(
  '(?i)\bFormat-Volume\b',
  '(?i)\bClear-Disk\b',
  '(?i)\bInitialize-Disk\b',
  '(?i)\bRemove-Partition\b',
  '(?i)\bdiskpart\b',
  '(?i)\bvssadmin\s+delete\s+shadows\b',
  '(?i)\bwevtutil\s+cl\b',
  '(?i)\bClear-EventLog\b',
  '(?i)\bStop-Computer\b',
  '(?i)\bRestart-Computer\b',
  '(?i)\bshutdown\s+[-/][a-z]',
  '(?i)\bSet-MpPreference\b.*\bDisable',
  '(?i)\bAdd-MpPreference\b.*\bExclusion',
  '(?i)\bRemove-LocalUser\b',
  '(?i)\bnet\s+user\s+\S+\s+/delete\b'
)
Log "=== vigia iniciado; versao=3 usuario=$env:USERNAME admin=$isAdmin ==="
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
  $texto = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
  $motivo = $null
  foreach ($b in $bloqueios) {
    if ($texto -match $b) { $motivo = $b; break }
  }
  if ($motivo) {
    Log "BLOQUEADO $id motivo=$motivo"
    $aviso = "BLOQUEADO pela lista de comandos destrutivos ($motivo). Reformule sem esse trecho ou peca autorizacao ao dono deste computador."
    $bloqueado = [ordered]@{
      id = $id
      exit = 126
      timeout = $false
      started = (Get-Date).ToString('o')
      finished = (Get-Date).ToString('o')
      stdout = ''
      stderr = $aviso
    } | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText((Join-Path $out "$id.json"), $bloqueado, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
    continue
  }
  Log "executando $id ($($f.Name), $($s2) bytes)"
  $started = (Get-Date).ToString('o')
  try {
    # System.Diagnostics.Process garante ExitCode. Start-Process -PassThru com
    # redirecionamento pode deixar ExitCode nulo apos WaitForExit(int).
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $f.FullName + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $finished = $proc.WaitForExit(600000)
    $timedOut = -not $finished
    if ($timedOut) { try { $proc.Kill() } catch {} }
    if ($proc.HasExited) { try { $proc.WaitForExit() } catch {} }
    $outText = ''
    $errText = ''
    try { if ($outTask.Wait(5000)) { $outText = $outTask.Result } } catch {}
    try { if ($errTask.Wait(5000)) { $errText = $errTask.Result } } catch {}
    if ($null -eq $outText) { $outText = '' }
    if ($null -eq $errText) { $errText = '' }
    $exit = if ($proc.HasExited) { [int]$proc.ExitCode } else { -1 }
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
