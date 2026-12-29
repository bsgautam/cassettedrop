# Review-only actual Mini visual gate, capture only owned HWND on clean CI.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ProjectDirectory,[Parameter(Mandatory=$true)][string]$PngPath)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP){throw 'Mini visual review requires disposable GitHub hosted Windows runner'}
$ProjectDirectory=(Resolve-Path -LiteralPath $ProjectDirectory).Path
$PngPath=[IO.Path]::GetFullPath($PngPath)
$ready=$PngPath+'.ready'
if((Test-Path -LiteralPath $PngPath) -or (Test-Path -LiteralPath $ready)){throw 'Choose fresh screenshot artifact path'}
if(!(Test-Path (Join-Path $ProjectDirectory 'lib\mini_visual_probe.dart'))){throw 'Mini review entrypoint missing'}
Push-Location $ProjectDirectory
$proc=$null;$sentinel=$null;$bitmap=$null;$graphics=$null
$oldReady=$env:CASSETTEDROP_MINI_VISUAL_READY
try{
 & flutter build windows --release --target=lib/mini_visual_probe.dart --no-pub
 if($LASTEXITCODE -ne 0){throw 'Native Mini visual fixture compilation failed'}
 $exe=Join-Path $ProjectDirectory 'build\windows\x64\runner\Release\CassetteDrop.exe'
 if(!(Test-Path -LiteralPath $exe)){throw 'Mini fixture executable missing'}
 $env:CASSETTEDROP_MINI_VISUAL_READY=$ready
 $proc=Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) -PassThru
 $deadline=[Diagnostics.Stopwatch]::StartNew()
 while(!(Test-Path -LiteralPath $ready) -and $deadline.ElapsedMilliseconds -lt 30000){
   if($proc.HasExited){throw "Mini fixture terminated before readiness: $($proc.ExitCode)"}
   Start-Sleep -Milliseconds 150
 }
 if(!(Test-Path -LiteralPath $ready)){throw 'Real Mini fixture did not confirm native entry'}
 if((Get-Content -LiteralPath $ready -Raw).Trim() -ne 'MINI_VISUAL_FIXTURE_READY'){throw 'Unexpected Mini fixture readiness marker'}
 $proc.Refresh();$hwnd=$proc.MainWindowHandle
 if($hwnd -eq [IntPtr]::Zero){throw 'No actual Mini HWND exposed by hosted desktop'}
 Add-Type -AssemblyName System.Windows.Forms
 Add-Type -AssemblyName System.Drawing
 Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MiniVisualNative{
 [StructLayout(LayoutKind.Sequential)]public struct RECT{public int L,T,R,B;}
 [StructLayout(LayoutKind.Sequential)]public struct POINT{public int X,Y;}
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr w,out RECT r);
 [DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr w,out uint pid);
 [DllImport("user32.dll")]public static extern uint GetDpiForWindow(IntPtr w);
 [DllImport("user32.dll")]public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
 [DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr w,IntPtr after,int x,int y,int cx,int cy,uint flags);
 [DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr w);
 [DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")]public static extern IntPtr WindowFromPoint(POINT p);
 [DllImport("user32.dll")]public static extern IntPtr GetAncestor(IntPtr w,uint flags);
 [DllImport("user32.dll")]public static extern int GetWindowRgn(IntPtr w,IntPtr r);
 [DllImport("gdi32.dll")]public static extern IntPtr CreateRectRgn(int l,int t,int r,int b);
 [DllImport("gdi32.dll")]public static extern bool PtInRegion(IntPtr r,int x,int y);
 [DllImport("gdi32.dll")]public static extern bool DeleteObject(IntPtr r);
 public static bool IsRootAt(IntPtr expected,int x,int y){
  IntPtr h=WindowFromPoint(new POINT{X=x,Y=y});
  return h==expected||GetAncestor(h,2)==expected;
 }
 public static bool RegionObserved(IntPtr w,int width,int height){
  IntPtr r=CreateRectRgn(0,0,0,0);if(r==IntPtr.Zero)return false;
  try{return GetWindowRgn(w,r)!=0 && PtInRegion(r,width/2,height/2) &&
   !PtInRegion(r,0,0)&&!PtInRegion(r,width-1,0)&&!PtInRegion(r,0,height-1)&&!PtInRegion(r,width-1,height-1);}
  finally{DeleteObject(r);}
 }
}
'@
 $oldDpi=[MiniVisualNative]::SetThreadDpiAwarenessContext([IntPtr](-4))
 try{
  $owner=[uint32]0
  [MiniVisualNative]::GetWindowThreadProcessId($hwnd,[ref]$owner)|Out-Null
  if($owner -ne $proc.Id){throw 'Refuse screenshot of HWND not owned by review fixture'}
  $rect=[MiniVisualNative+RECT]::new()
  if(![MiniVisualNative]::GetWindowRect($hwnd,[ref]$rect)){throw 'Mini native bounds unavailable'}
  $w=$rect.R-$rect.L;$h=$rect.B-$rect.T;$dpi=[MiniVisualNative]::GetDpiForWindow($hwnd)
  if(!$dpi -or $w -lt 150 -or $h -lt 70 -or [math]::Abs($h-$w*96/202) -gt 3){throw 'Mini physical size/aspect does not match actual cassette'}
  if(![MiniVisualNative]::RegionObserved($hwnd,$w,$h)){throw 'Real native cassette corner clipping absent'}
  # Own a separate background sentinel, not screenshot of arbitrary desktop.
  $sentinel=[Windows.Forms.Form]::new()
  $sentinel.FormBorderStyle=[Windows.Forms.FormBorderStyle]::None
  $sentinel.StartPosition=[Windows.Forms.FormStartPosition]::Manual
  $sentinel.ShowInTaskbar=$false
  $sentinel.BackColor=[Drawing.Color]::FromArgb(240,0,225)
  $sentinel.SetBounds($rect.L,$rect.T,$w,$h)
  $sentinel.Show()
  [Windows.Forms.Application]::DoEvents()
  # Test-only foreground arrangement. Production never calls this.
  if(![MiniVisualNative]::SetForegroundWindow($hwnd)){throw 'Interactive foreground unavailable for own fixture'}
  if(![MiniVisualNative]::SetWindowPos($sentinel.Handle,$hwnd,$rect.L,$rect.T,$w,$h,0x50)){throw 'Cannot place owned visual sentinel behind Mini'}
  [Windows.Forms.Application]::DoEvents()
  Start-Sleep -Milliseconds 500
  [Windows.Forms.Application]::DoEvents()
  if([MiniVisualNative]::GetForegroundWindow() -ne $hwnd){throw 'Fixture not foreground; refuse capture'}
  if(![MiniVisualNative]::IsRootAt($hwnd,$rect.L+[int]($w/2),$rect.T+[int]($h/2))){throw 'Mini center obstructed'}
  foreach($x in @(($rect.L+1),($rect.R-2))){foreach($y in @(($rect.T+1),($rect.B-2))){
   if(![MiniVisualNative]::IsRootAt($sentinel.Handle,$x,$y)){throw 'Outside native region does not reveal exact owned sentinel'}
  }}
  $bitmap=[Drawing.Bitmap]::new($w,$h,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $graphics=[Drawing.Graphics]::FromImage($bitmap)
  $graphics.CopyFromScreen($rect.L,$rect.T,0,0,$bitmap.Size,[Drawing.CopyPixelOperation]::SourceCopy)
  function IsSentinel([Drawing.Color]$p){return ([math]::Abs([int]$p.R-240) -le 4 -and $p.G -le 4 -and [math]::Abs([int]$p.B-225) -le 4)}
  foreach($x in @(1,($w-2))){foreach($y in @(1,($h-2))){if(!(IsSentinel ($bitmap.GetPixel($x,$y)))){throw 'Captured corners not transparent to owned sentinel'}}}
  $colors=[Collections.Generic.HashSet[int]]::new()
  for($ix=2;$ix -lt 10;$ix++){for($iy=2;$iy -lt 8;$iy++){
   $color=$bitmap.GetPixel([int]($w*$ix/12),[int]($h*$iy/10))
   if(IsSentinel $color){throw 'Unexpected transparent hole inside cassette'}
   $colors.Add(($color.R -shr 4)*256+($color.G -shr 4)*16+($color.B -shr 4))|Out-Null
  }}
  if($colors.Count -lt 4){throw 'Mini screenshot appears blank or flat; refuse visual pass'}
  $bitmap.Save($PngPath,[Drawing.Imaging.ImageFormat]::Png)
  Write-Host "PASS actual native Mini cassette screenshot: $($w)x$($h)px at $dpi DPI, outside corners reveal owned sentinel, opaque interior/art"
 }finally{if($oldDpi -ne [IntPtr]::Zero){[MiniVisualNative]::SetThreadDpiAwarenessContext($oldDpi)|Out-Null}}
}finally{
 if($graphics){$graphics.Dispose()}
 if($bitmap){$bitmap.Dispose()}
 if($sentinel){$sentinel.Close();$sentinel.Dispose()}
 if($proc){if(!$proc.HasExited){$proc.Kill();if(!$proc.WaitForExit(5000)){throw 'Mini fixture did not terminate'}};$proc.Dispose()}
 $env:CASSETTEDROP_MINI_VISUAL_READY=$oldReady
 Pop-Location
}
