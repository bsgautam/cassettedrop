@echo off
setlocal
set "BUBBLE_SRC=%~dp0"
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $src=$env:BUBBLE_SRC; $dir=Join-Path $env:LOCALAPPDATA 'CassetteDrop'; New-Item -Path $dir -ItemType Directory -Force | Out-Null; Copy-Item -LiteralPath (Join-Path $src 'CassetteDrop.cmd') -Destination $dir -Force; Copy-Item -LiteralPath (Join-Path $src 'CassetteDrop.ico') -Destination $dir -Force; Copy-Item -LiteralPath (Join-Path $src 'Uninstall-CassetteDrop.cmd') -Destination $dir -Force; $menu=[Environment]::GetFolderPath('Programs'); $ws=New-Object -ComObject WScript.Shell; $s=$ws.CreateShortcut((Join-Path $menu 'CassetteDrop.lnk')); $s.TargetPath=(Join-Path $dir 'CassetteDrop.cmd'); $s.WorkingDirectory=$dir; $s.IconLocation=(Join-Path $dir 'CassetteDrop.ico'); $s.Description='CassetteDrop file sharing'; $s.WindowStyle=7; $s.Save(); Write-Host 'CassetteDrop was added to your Start menu.'"
if errorlevel 1 (
  echo Installation did not complete. Open CassetteDrop.cmd directly instead.
  pause
  exit /b 1
)
echo Launch CassetteDrop from the Start menu, or run CassetteDrop.cmd.
pause
