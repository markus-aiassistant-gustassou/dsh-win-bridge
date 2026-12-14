$root = Join-Path $env:USERPROFILE 'DSH'
Set-Content -Path (Join-Path $root 'parar-vigia.txt') -Value 'parar' -Encoding ascii
Start-Sleep -Seconds 3
Stop-ScheduledTask -TaskName 'DSH - vigia Windows' -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName 'DSH - vigia Windows' -Confirm:$false -ErrorAction SilentlyContinue
Write-Host 'Vigia parado e removido do logon.'
