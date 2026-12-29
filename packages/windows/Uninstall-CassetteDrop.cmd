@echo off
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $p=Join-Path ([Environment]::GetFolderPath('Programs')) 'CassetteDrop.lnk'; if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}; $dir=Join-Path $env:LOCALAPPDATA 'CassetteDrop'; if(Test-Path -LiteralPath $dir){Remove-Item -LiteralPath $dir -Recurse -Force}; Write-Host 'CassetteDrop launcher removed. Browser site data and downloaded files were not changed.'"
pause
