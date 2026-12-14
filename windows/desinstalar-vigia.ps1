$root = Join-Path $env:USERPROFILE 'DSH'
Set-Content -Path (Join-Path $root 'parar-vigia.txt') -Value 'parar' -Encoding ascii
Start-Sleep -Seconds 3
Stop-ScheduledTask -TaskName 'DSH - vigia usuario' -ErrorAction SilentlyContinue
Stop-ScheduledTask -TaskName 'DSH - vigia admin' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'DSH - vigia usuario' -Confirm:$false -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'DSH - vigia admin' -Confirm:$false -ErrorAction SilentlyContinue
Write-Host 'Vigia parado e removido do logon.'
