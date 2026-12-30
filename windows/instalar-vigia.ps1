$ErrorActionPreference = 'Stop'
$root = Join-Path $env:USERPROFILE 'DSH'
New-Item -ItemType Directory -Force -Path (Join-Path $root 'comandos'),(Join-Path $root 'resultados'),(Join-Path $root 'executados'),(Join-Path $root 'cancelar'),(Join-Path $root 'executados\cancelados'),(Join-Path $env:USERPROFILE 'DSH-trabalho\rodando') | Out-Null
Remove-Item (Join-Path $root 'parar-vigia.txt') -Force -ErrorAction SilentlyContinue
$watch = Join-Path $root 'dsh-watch.ps1'
if (-not (Test-Path $watch)) { throw "Nao encontrei $watch. A ponte copiou os arquivos?" }
$taskName = 'DSH - vigia Windows'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watch`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Stop-ScheduledTask -TaskName 'DSH - vigia admin' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'DSH - vigia admin' -Confirm:$false -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName 'DSH - vigia usuario' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'DSH - vigia usuario' -Confirm:$false -ErrorAction SilentlyContinue
Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 2
Get-ScheduledTask -TaskName $taskName | Select-Object TaskName, State
Write-Host 'Vigia instalado com permissao total.'
