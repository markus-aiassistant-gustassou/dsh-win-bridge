$ErrorActionPreference = 'Stop'
$root = Join-Path $env:USERPROFILE 'DSH'
New-Item -ItemType Directory -Force -Path (Join-Path $root 'comandos'),(Join-Path $root 'comandos-admin'),(Join-Path $root 'resultados'),(Join-Path $root 'executados'),(Join-Path $root 'rejeitados'),(Join-Path $root 'expirados') | Out-Null
Remove-Item (Join-Path $root 'parar-vigia.txt') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $root 'parar-vigia-admin.txt') -Force -ErrorAction SilentlyContinue
$watchUser = Join-Path $root 'dsh-watch.ps1'
$watchAdmin = Join-Path $root 'dsh-watch-admin.ps1'
$config = Join-Path $root 'dsh-watch-admin.config.json'
if (-not (Test-Path $watchUser)) { throw "Nao encontrei $watchUser. A ponte copiou os arquivos?" }
if (-not (Test-Path $watchAdmin)) { throw "Nao encontrei $watchAdmin. A ponte copiou os arquivos?" }
if (-not (Test-Path $config)) { throw "Nao encontrei $config. A ponte copiou os arquivos?" }
icacls $config /inheritance:r /grant "$env:USERNAME:F" /grant "*S-1-5-32-544:F" /grant "*S-1-5-18:F" | Out-Null
$userAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watchUser`""
$userTrigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$userPrincipal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
$userSettings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName 'DSH - vigia usuario' -Action $userAction -Trigger $userTrigger -Principal $userPrincipal -Settings $userSettings -Force | Out-Null
$adminAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$watchAdmin`""
$adminTrigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$adminPrincipal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
$adminSettings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskName 'DSH - vigia admin' -Action $adminAction -Trigger $adminTrigger -Principal $adminPrincipal -Settings $adminSettings -Force | Out-Null
Stop-ScheduledTask -TaskName 'DSH - vigia Windows' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'DSH - vigia Windows' -Confirm:$false -ErrorAction SilentlyContinue
Start-ScheduledTask -TaskName 'DSH - vigia usuario'
Start-ScheduledTask -TaskName 'DSH - vigia admin'
Start-Sleep -Seconds 2
Get-ScheduledTask -TaskName 'DSH - vigia usuario','DSH - vigia admin' | Select-Object TaskName, State
Write-Host 'Vigias instalados: usuario (sem admin) e admin (com aprovacao).'
