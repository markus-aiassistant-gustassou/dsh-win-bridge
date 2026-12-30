# DSH - cancela um trabalho SSH no Windows pelo PID gravado no registro.
# Nunca procura processo por nome. Codigos: 0 entregue, 3 nao esta rodando, 1 erro.
param(
  [Parameter(Mandatory = $true)][string]$Id,
  [string]$Motivo = 'cancelar'
)
$ErrorActionPreference = 'Continue'
$base = $PSScriptRoot
if (-not $base) { $base = Join-Path $env:USERPROFILE 'DSH-trabalho' }
$jobs = Join-Path $base 'jobs'
$log = Join-Path $base 'ssh-jobs.log'
function Log($m) {
  $linha = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m
  try { Add-Content -LiteralPath $log -Value $linha -Encoding utf8 } catch {}
}
if ($Id -notmatch '^[0-9a-f]{12}$') { Log "cancelar recusado id invalido $Id"; exit 2 }
if ($Motivo -ne 'cancelar' -and $Motivo -ne 'timeout') { Log "cancelar recusado motivo invalido $Id"; exit 2 }
$recordPath = Join-Path $jobs "$Id.json"
if (-not (Test-Path -LiteralPath $recordPath)) { Log "cancelar sem registro $Id"; exit 3 }
try {
  $rec = Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json
  $pidChild = [int]$rec.pid
  $recTime = [datetime]::Parse([string]$rec.started)
} catch { Log "cancelar registro invalido $Id : $($_.Exception.Message)"; exit 1 }
$p = Get-Process -Id $pidChild -ErrorAction SilentlyContinue
if (-not $p) { Log "cancelar nao rodando $Id pid=$pidChild"; exit 3 }
try {
  if ([math]::Abs(($p.StartTime - $recTime).TotalSeconds) -gt 10) {
    Log "cancelar recusado pid divergente $Id pid=$pidChild"
    exit 1
  }
} catch { Log "cancelar sem conferencia de inicio $Id pid=$pidChild"; exit 1 }
$markerPath = Join-Path $jobs "$Id.cancelado.txt"
[System.IO.File]::WriteAllText($markerPath, $Motivo, (New-Object System.Text.UTF8Encoding($false)))
Log "cancelar $Id pid=$pidChild motivo=$Motivo"
try { & taskkill.exe /PID $pidChild /T /F | Out-Null } catch { Log "cancelar taskkill falhou $Id pid=$pidChild : $($_.Exception.Message)"; exit 1 }
exit 0
