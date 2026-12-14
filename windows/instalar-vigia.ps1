$ErrorActionPreference = 'Stop'
$root = Join-Path $env:USERPROFILE 'DSH'
New-Item -ItemType Directory -Force -Path (Join-Path $root 'comandos'),(Join-Path $root 'resultados'),(Join-Path $root 'executados') | Out-Null
Remove-Item (Join-Path $root 'parar-vigia.txt') -Force -ErrorAction SilentlyContinue
$watch = Join-Path $root 'dsh-watch.ps1'
if (-not (Test-Path $watch)) { throw "Nao encontrei $watch. A ponte copiou os arquivos?" }
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watch`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName 'DSH - vigia Windows' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'DSH - vigia Windows'
Start-Sleep -Seconds 2
Get-ScheduledTask -TaskName 'DSH - vigia Windows' | Select-Object TaskName, State
Write-Host 'Vigia instalado e iniciado.'
Write-Host "Log: $root\dsh-watch.log"
