# DSH - vigia de comandos do Windows (versao 4)
# Roda no logon como administrador, na sessao interativa. Le comandos\*.ps1,
# executa varios ao mesmo tempo e grava resultados\<id>.json de forma atomica.
# Cabecalhos aceitos nas primeiras 12 linhas:
#   # DSH-WIN-EXEC <id de 12 hex>
#   # DSH-TIMEOUT <segundos>     (padrao 600)
#   # DSH-EXCLUSIVE 1            (so comeca quando nenhum outro exclusivo roda)
# Cancelamento: arquivo cancelar\<id>.txt com "cancelar" ou "timeout".
# Registro dos processos vivos fica fora da pasta espelhada, em
# DSH-trabalho\rodando\<id>.json, para o reinicio do vigia recuperar o estado.
$ErrorActionPreference = 'Continue'
$root = Join-Path $env:USERPROFILE 'DSH'
$in = Join-Path $root 'comandos'
$out = Join-Path $root 'resultados'
$done = Join-Path $root 'executados'
$ignorados = Join-Path $done 'ignorados'
$cancelDir = Join-Path $root 'cancelar'
$canceladosDir = Join-Path $done 'cancelados'
$stop = Join-Path $root 'parar-vigia.txt'
$log = Join-Path $root 'dsh-watch.log'
$rodandoDir = Join-Path $env:USERPROFILE 'DSH-trabalho\rodando'
New-Item -ItemType Directory -Force -Path $in,$out,$done,$ignorados,$cancelDir,$canceladosDir,$rodandoDir | Out-Null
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
# Quantos comandos simultaneos. Padrao 4, ajustavel em dsh-watch.config.json.
$maxSimultaneous = 4
$configPath = Join-Path $root 'dsh-watch.config.json'
if (Test-Path -LiteralPath $configPath) {
  try {
    $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    $v = [int]$cfg.maxSimultaneous
    if ($v -ge 1 -and $v -le 16) { $maxSimultaneous = $v }
  } catch {}
}
$utf8SemBom = New-Object System.Text.UTF8Encoding($false)
function Write-JsonAtomic($Path, $Obj) {
  $json = $Obj | ConvertTo-Json -Depth 5
  $tmp = "$Path.tmp-$PID"
  [System.IO.File]::WriteAllText($tmp, [string]$json, $script:utf8SemBom)
  Move-Item -LiteralPath $tmp -Destination $Path -Force
}
function Write-Result($Id, $ExitCode, $TimedOut, $Cancelled, $StartedIso, $StdoutText, $StderrText) {
  $r = [ordered]@{
    id = $Id
    exit = $ExitCode
    timeout = [bool]$TimedOut
    cancelled = [bool]$Cancelled
    started = $StartedIso
    finished = (Get-Date).ToString('o')
    stdout = [string]$StdoutText
    stderr = [string]$StderrText
  }
  Write-JsonAtomic (Join-Path $out "$Id.json") $r
}
function Kill-Tree([int]$ProcessId) {
  try { & taskkill.exe /PID $ProcessId /T /F | Out-Null } catch {
    try {
      $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
      if ($p) { $p.Kill() }
    } catch {}
  }
}
function Test-ProcessMatches([int]$ProcessId, [datetime]$ExpectedStart) {
  $p = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
  if (-not $p) { return $false }
  try { return [math]::Abs(($p.StartTime - $ExpectedStart).TotalSeconds) -le 10 } catch { return $false }
}
function Read-Headers($Path) {
  $id = $null
  $timeoutSec = 600
  $exclusive = $false
  $lines = Get-Content -LiteralPath $Path -Encoding UTF8 -TotalCount 12 -ErrorAction SilentlyContinue
  foreach ($line in @($lines)) {
    $t = ([string]$line) -replace '^\uFEFF', ''
    if ($t -match '^# DSH-WIN-EXEC ([0-9a-f]{12})\s*$') { $id = $Matches[1] }
    elseif ($t -match '^# DSH-TIMEOUT\s+(\d+)\s*$') {
      $v = [int]$Matches[1]
      if ($v -gt 0) { $timeoutSec = $v }
    }
    elseif ($t -match '^# DSH-EXCLUSIVE\s+1\s*$') { $exclusive = $true }
  }
  return [pscustomobject]@{ Id = $id; Timeout = $timeoutSec; Exclusive = $exclusive }
}
# Recuperacao: o que estava rodando quando o vigia anterior caiu nao roda de novo.
function RecuperarRodando {
  $regs = Get-ChildItem -LiteralPath $rodandoDir -Filter '*.json' -File -ErrorAction SilentlyContinue
  foreach ($reg in @($regs)) {
    $id = $null; $pidChild = 0; $startedIso = (Get-Date).ToString('o'); $scriptName = $null
    try {
      $rec = Get-Content -LiteralPath $reg.FullName -Encoding UTF8 -Raw | ConvertFrom-Json
      $id = [string]$rec.id
      $pidChild = [int]$rec.pid
      if ($rec.started) { $startedIso = [string]$rec.started }
      if ($rec.script) { $scriptName = [string]$rec.script }
    } catch {}
    if (-not $id -or $id -notmatch '^[0-9a-f]{12}$') {
      Remove-Item -LiteralPath $reg.FullName -Force -ErrorAction SilentlyContinue
      continue
    }
    $vivo = $false
    if ($pidChild -gt 0) {
      $exp = Get-Date
      try { $exp = [datetime]::Parse($startedIso) } catch {}
      if (Test-ProcessMatches $pidChild $exp) {
        $vivo = $true
        Kill-Tree $pidChild
      }
    }
    if (-not (Test-Path (Join-Path $out "$id.json"))) {
      Write-Result $id -2 $false $true $startedIso '' 'vigia reiniciado durante a execucao; comando interrompido'
    }
    $candidatos = @()
    if ($scriptName) { $candidatos += Join-Path $in $scriptName }
    $candidatos += Join-Path $in "$id.ps1"
    foreach ($cand in $candidatos) {
      if (Test-Path -LiteralPath $cand) {
        Move-Item -LiteralPath $cand -Destination (Join-Path $done ([IO.Path]::GetFileName($cand))) -Force -ErrorAction SilentlyContinue
        break
      }
    }
    Remove-Item -LiteralPath $reg.FullName -Force -ErrorAction SilentlyContinue
    Log "recuperado $id pid=$pidChild vivo=$vivo"
  }
}
Log "=== vigia iniciado; versao=4 usuario=$env:USERNAME admin=$isAdmin maxSimultaneous=$maxSimultaneous ==="
Log "pasta=$root"
RecuperarRodando
$running = @()
$visto = @{}
while ($true) {
  # 1. Pedidos de cancelamento que chegaram.
  $cancelFiles = Get-ChildItem -LiteralPath $cancelDir -Filter '*.txt' -File -ErrorAction SilentlyContinue
  foreach ($cf in @($cancelFiles)) {
    $cid = [IO.Path]::GetFileNameWithoutExtension($cf.Name)
    $motivo = 'cancelar'
    try {
      $conteudo = (Get-Content -LiteralPath $cf.FullName -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -First 1)
      if ($conteudo) { $motivo = ([string]$conteudo).Trim().ToLower() }
    } catch {}
    if ($motivo -ne 'timeout') { $motivo = 'cancelar' }
    if ($cid -notmatch '^[0-9a-f]{12}$') {
      Move-Item -LiteralPath $cf.FullName -Destination (Join-Path $canceladosDir $cf.Name) -Force -ErrorAction SilentlyContinue
      continue
    }
    $job = $running | Where-Object { $_.Id -eq $cid } | Select-Object -First 1
    if ($job) {
      if (Test-ProcessMatches $job.Pid $job.StartedDt) {
        if (-not $job.KillSent) { Kill-Tree $job.Pid; $job.KillSent = $true }
        $job.CancelRequested = $true
        $job.CancelReason = $motivo
        Log "cancelar recebido $cid pid=$($job.Pid) motivo=$motivo"
      } else {
        Log "cancelar recusado (pid divergente) $cid pid=$($job.Pid) motivo=$motivo"
      }
    } else {
      # Nao esta rodando: pode estar na fila. Se estiver, nao deixa executar.
      $fila = Get-ChildItem -LiteralPath $in -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime
      $alvo = $null
      foreach ($qf in @($fila)) {
        $h = Read-Headers $qf.FullName
        if ($h.Id -eq $cid) { $alvo = $qf; break }
      }
      if ($alvo) {
        $agora = (Get-Date).ToString('o')
        if ($motivo -eq 'timeout') {
          Write-Result $cid -1 $true $false $agora '' 'tempo esgotado antes de iniciar'
        } else {
          Write-Result $cid 130 $false $true $agora '' 'cancelado antes de iniciar'
        }
        Move-Item -LiteralPath $alvo.FullName -Destination (Join-Path $done $alvo.Name) -Force -ErrorAction SilentlyContinue
        $visto.Remove($alvo.FullName)
        Log "cancelado na fila $cid motivo=$motivo"
      } else {
        Log "cancelar sem comando rodando $cid motivo=$motivo"
      }
    }
    Move-Item -LiteralPath $cf.FullName -Destination (Join-Path $canceladosDir $cf.Name) -Force -ErrorAction SilentlyContinue
  }
  # 2. Tempo limite de cada processo vivo.
  foreach ($job in @($running)) {
    if (-not $job.KillSent -and ((Get-Date) - $job.StartedDt).TotalSeconds -gt $job.TimeoutSec) {
      $job.TimedOut = $true
      $job.KillSent = $true
      if (Test-ProcessMatches $job.Pid $job.StartedDt) { Kill-Tree $job.Pid }
      Log "tempo esgotado $job.Id pid=$($job.Pid) limite=$($job.TimeoutSec)s"
    }
  }
  # 3. Quem terminou ganha resultado agora, sem segurar os outros.
  foreach ($job in @($running)) {
    if (-not $job.ExitedAt -and $job.Proc.HasExited) { $job.ExitedAt = Get-Date }
    if (-not $job.Proc.HasExited) { continue }
    $streamsOk = $job.OutTask.IsCompleted -and $job.ErrTask.IsCompleted
    $esperouStream = ((Get-Date) - $job.ExitedAt).TotalSeconds -gt 5
    if (-not $streamsOk -and -not $esperouStream) { continue }
    $outText = ''
    $errText = ''
    try { if ($job.OutTask.IsCompleted) { $outText = [string]$job.OutTask.Result } } catch {}
    try { if ($job.ErrTask.IsCompleted) { $errText = [string]$job.ErrTask.Result } } catch {}
    if ($null -eq $outText) { $outText = '' }
    if ($null -eq $errText) { $errText = '' }
    $cancelled = $false
    $timedOut = [bool]$job.TimedOut
    if ($job.CancelRequested -and $job.CancelReason -eq 'timeout') { $timedOut = $true }
    if ($job.CancelRequested -and $job.CancelReason -eq 'cancelar') { $cancelled = $true }
    $exit = -1
    if ($cancelled) { $exit = 130 }
    elseif ($timedOut) { $exit = -1 }
    elseif ($job.Proc.HasExited) { try { $exit = [int]$job.Proc.ExitCode } catch { $exit = -1 } }
    Write-Result $job.Id $exit $timedOut $cancelled $job.StartedIso $outText $errText
    Move-Item -LiteralPath $job.File.FullName -Destination (Join-Path $done $job.File.Name) -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $rodandoDir "$($job.Id).json") -Force -ErrorAction SilentlyContinue
    try { $job.Proc.Dispose() } catch {}
    Log "terminado $($job.Id) exit=$exit timeout=$timedOut cancelled=$cancelled"
    $running = @($running | Where-Object { $_ -ne $job })
  }
  # 4. Parar so depois que o que esta rodando terminar (comportamento da versao 3).
  if ((Test-Path $stop) -and $running.Count -eq 0) { break }
  # 5. Comecar comandos novos ate o limite, respeitando exclusivos.
  if ($running.Count -lt $maxSimultaneous) {
    $someNome = @($visto.Keys)
    foreach ($k in $someNome) {
      if (-not (Test-Path -LiteralPath $k)) { $visto.Remove($k) }
    }
    $fila = Get-ChildItem -LiteralPath $in -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime
    $houveProgresso = $false
    foreach ($f in @($fila)) {
      if ($running.Count -ge $maxSimultaneous) { break }
      if (-not (Test-Path -LiteralPath $f.FullName)) { continue }
      $entry = $visto[$f.FullName]
      if (-not $entry) {
        $visto[$f.FullName] = [pscustomobject]@{ Size = $f.Length; Since = [datetime]::UtcNow }
        continue
      }
      if ($entry.Size -ne $f.Length) {
        $entry.Size = $f.Length
        $entry.Since = [datetime]::UtcNow
        continue
      }
      if ((([datetime]::UtcNow) - $entry.Since).TotalMilliseconds -lt 400) { continue }
      $h = Read-Headers $f.FullName
      if (-not $h.Id) {
        Log "ignorado (sem cabecalho): $($f.Name)"
        Move-Item -LiteralPath $f.FullName -Destination (Join-Path $ignorados $f.Name) -Force -ErrorAction SilentlyContinue
        $visto.Remove($f.FullName)
        $houveProgresso = $true
        continue
      }
      $id = $h.Id
      # O arquivo continua em comandos enquanto roda. Sem este pulo, a releitura
      # da fila iniciaria o mesmo comando de novo ate encher as vagas (medido).
      if (@($running | Where-Object { $_.Id -eq $id }).Count -gt 0) { continue }
      if (Test-Path (Join-Path $out "$id.json")) {
        Log "ignorado (resultado ja existe): $id"
        Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
        $visto.Remove($f.FullName)
        $houveProgresso = $true
        continue
      }
      $algumExclusivoRodando = @($running | Where-Object { $_.Exclusive }).Count -gt 0
      if ($h.Exclusive -and $algumExclusivoRodando) { continue }
      $texto = Get-Content -LiteralPath $f.FullName -Encoding UTF8 -Raw -ErrorAction SilentlyContinue
      if ($null -eq $texto) { $texto = '' }
      $motivo = $null
      foreach ($b in $bloqueios) {
        if ($texto -match $b) { $motivo = $b; break }
      }
      if ($motivo) {
        Log "BLOQUEADO $id motivo=$motivo"
        $aviso = "BLOQUEADO pela lista de comandos destrutivos ($motivo). Reformule sem esse trecho ou peca autorizacao ao dono deste computador."
        $agoraIso = (Get-Date).ToString('o')
        Write-Result $id 126 $false $false $agoraIso '' $aviso
        Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
        $visto.Remove($f.FullName)
        $houveProgresso = $true
        continue
      }
      Log "executando $id ($($f.Name), $($f.Length) bytes) timeout=$($h.Timeout) exclusivo=$($h.Exclusive)"
      $startedIso = (Get-Date).ToString('o')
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
        # Sem isto a leitura usa a pagina de codigo do console (CP850) e o
        # acento da saida volta embaralhado no JSON (medido: acao vira mojibake).
        $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $psi.StandardErrorEncoding = New-Object System.Text.UTF8Encoding($false)
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $startedDt = Get-Date
        try { $startedDt = $proc.StartTime } catch {}
        $startedIso = $startedDt.ToString('o')
        $rec = [ordered]@{ id = $id; pid = $proc.Id; started = $startedIso; timeout = $h.Timeout; script = $f.Name }
        Write-JsonAtomic (Join-Path $rodandoDir "$id.json") $rec
        $running += [pscustomobject]@{
          Id = $id
          File = $f
          Proc = $proc
          OutTask = $outTask
          ErrTask = $errTask
          StartedDt = $startedDt
          StartedIso = $startedIso
          TimeoutSec = $h.Timeout
          Exclusive = [bool]$h.Exclusive
          Pid = $proc.Id
          TimedOut = $false
          CancelRequested = $false
          CancelReason = $null
          KillSent = $false
          ExitedAt = $null
        }
        $visto.Remove($f.FullName)
        $houveProgresso = $true
      } catch {
        $erro = $_.Exception.Message
        Log "ERRO $id : $erro"
        Write-Result $id -2 $false $false $startedIso '' ([string]$erro)
        Move-Item -LiteralPath $f.FullName -Destination (Join-Path $done $f.Name) -Force -ErrorAction SilentlyContinue
        $visto.Remove($f.FullName)
        $houveProgresso = $true
      }
    }
    # Progresso muda a fila (arquivo movido ou vaga preenchida): rele a pasta ja.
    if ($houveProgresso -and $running.Count -lt $maxSimultaneous) { continue }
  }
  Start-Sleep -Milliseconds 200
}
Log '=== vigia encerrado ==='
