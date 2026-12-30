# DSH -bootstrap de trabalhos SSH no Windows
# Roda numa sessao SSH. Inicia o script do trabalho herdando o console,
# grava o registro do processo e respeita o tempo limite pedido.
param(
  [Parameter(Mandatory = $true)][string]$Id,
  [Parameter(Mandatory = $true)][int]$TimeoutSec
)
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$base = $PSScriptRoot
if (-not $base) { $base = Join-Path $env:USERPROFILE 'DSH-trabalho' }
$jobs = Join-Path $base 'jobs'
New-Item -ItemType Directory -Force -Path $jobs | Out-Null
$log = Join-Path $base 'ssh-jobs.log'
function Log($m) {
  $linha = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m
  try { Add-Content -LiteralPath $log -Value $linha -Encoding utf8 } catch {}
}
# Limpa arquivos de trabalho com mais de 24 horas.
try {
  $corte = (Get-Date).AddHours(-24)
  Get-ChildItem -LiteralPath $jobs -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt $corte } |
    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
} catch {}
if ($Id -notmatch '^[0-9a-f]{12}$') { Log "bootstrap recusado id invalido $Id"; exit 2 }
$scriptPath = Join-Path $jobs "$Id.ps1"
$recordPath = Join-Path $jobs "$Id.json"
$markerPath = Join-Path $jobs "$Id.cancelado.txt"
if (-not (Test-Path -LiteralPath $scriptPath)) { Log "bootstrap sem script $Id"; exit 1 }
Remove-Item -LiteralPath $markerPath -Force -ErrorAction SilentlyContinue
Log "inicio $Id timeout=$TimeoutSec script=$scriptPath"
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = 'powershell.exe'
$psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $scriptPath + '"'
$psi.UseShellExecute = $false
# CreateNoWindow ligado quebra a heranca da saida nesta sessao SSH (medido na maquina).
$psi.CreateNoWindow = $false
$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
try { [void]$proc.Start() } catch { Log "falha ao iniciar $Id : $($_.Exception.Message)"; exit 1 }
$pidChild = $proc.Id
$started = Get-Date
try { $started = $proc.StartTime } catch {}
$rec = [ordered]@{ id = $Id; pid = $pidChild; started = $started.ToString('o'); script = $scriptPath; timeout = $TimeoutSec }
$tmpRecord = "$recordPath.tmp-$pidChild"
[System.IO.File]::WriteAllText($tmpRecord, ($rec | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
Move-Item -LiteralPath $tmpRecord -Destination $recordPath -Force
Log "rodando $Id pid=$pidChild"
$finished = $false
if ($TimeoutSec -gt 0) { $finished = $proc.WaitForExit($TimeoutSec * 1000) } else { $proc.WaitForExit(); $finished = $true }
$timedOut = $false
$exitCode = -1
if (-not $finished) {
  $timedOut = $true
  try { & taskkill.exe /PID $pidChild /T /F | Out-Null } catch {}
  try { $proc.WaitForExit(10000) | Out-Null } catch {}
}
if ($proc.HasExited) { try { $exitCode = [int]$proc.ExitCode } catch { $exitCode = -1 } }
$cancelled = Test-Path -LiteralPath $markerPath
Remove-Item -LiteralPath $recordPath -Force -ErrorAction SilentlyContinue
if ($cancelled) { Log "cancelado $Id pid=$pidChild exit=$exitCode"; exit 130 }
if ($timedOut) { Log "timeout $Id pid=$pidChild"; exit 124 }
Log "fim $Id pid=$pidChild exit=$exitCode"
exit $exitCode
