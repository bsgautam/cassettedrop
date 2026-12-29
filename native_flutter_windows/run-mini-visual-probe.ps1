# Review-only actual Mini visual gate, capture only owned HWND on clean CI.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ProjectDirectory,[Parameter(Mandatory=$true)][string]$PngPath)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP){throw 'Mini visual review requires disposable GitHub hosted Windows runner'}
$ProjectDirectory=(Resolve-Path -LiteralPath $ProjectDirectory).Path
$PngPath=[IO.Path]::GetFullPath($PngPath)
$ready=$PngPath+'.ready'
$waiting=$ready+'.waiting';$go=$ready+'.go';$stage=$ready+'.stage'
foreach($p in @($PngPath,$ready,$waiting,$go,$stage)){if(Test-Path -LiteralPath $p){throw 'Choose fresh screenshot artifact path'}}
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
 Add-Type -AssemblyName System.Windows.Forms
 Add-Type -AssemblyName System.Drawing
 Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MiniVisualNative{
 [StructLayout(LayoutKind.Sequential)]public struct RECT{public int L,T,R,B;}
 [StructLayout(LayoutKind.Sequential)]public struct POINT{public int X,Y;}
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr w,out RECT r);
 [DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr w);
 [DllImport("user32.dll")]public static extern bool IsIconic(IntPtr w);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern int GetWindowText(IntPtr w,System.Text.StringBuilder text,int capacity);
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
  # The first Dart post-frame callback may precede runner Show(). Handshake:
  # wait for both a real rendered fixture frame and its *visible* owned HWND,
  # arrange test-only foreground, then allow Dart to call normal production enter.
  $deadline=[Diagnostics.Stopwatch]::StartNew()
  $hwnd=[IntPtr]::Zero
  while($deadline.ElapsedMilliseconds -lt 15000){
    $proc.Refresh()
    if($proc.HasExited){throw "Mini fixture terminated before normal window readiness: $($proc.ExitCode)"}
    $hwnd=$proc.MainWindowHandle
    if((Test-Path -LiteralPath $waiting) -and $hwnd -ne [IntPtr]::Zero -and [MiniVisualNative]::IsWindowVisible($hwnd) -and ![MiniVisualNative]::IsIconic($hwnd)){break}
    Start-Sleep -Milliseconds 100
  }
  if(!(Test-Path -LiteralPath $waiting) -or $hwnd -eq [IntPtr]::Zero -or ![MiniVisualNative]::IsWindowVisible($hwnd) -or [MiniVisualNative]::IsIconic($hwnd)){throw 'Review fixture normal visible HWND did not become ready'}
  $owner=[uint32]0
  [MiniVisualNative]::GetWindowThreadProcessId($hwnd,[ref]$owner)|Out-Null
  if($owner -ne $proc.Id){throw 'Refuse foreground of HWND not owned by review fixture'}
  $title=[Text.StringBuilder]::new(128)
  [MiniVisualNative]::GetWindowText($hwnd,$title,$title.Capacity)|Out-Null
  if($title.ToString() -ne 'CassetteDrop'){throw 'Unexpected review native window title'}
  $normal=[MiniVisualNative+RECT]::new()
  if(![MiniVisualNative]::GetWindowRect($hwnd,[ref]$normal) -or $normal.R-$normal.L -lt 400 -or $normal.B-$normal.T -lt 250){throw 'Actual normal Flutter placement not ready'}
  if([MiniVisualNative]::GetForegroundWindow() -ne $hwnd){
    if(![MiniVisualNative]::SetForegroundWindow($hwnd)){throw 'Test-only foreground of owned review window refused'}
    Start-Sleep -Milliseconds 150
  }
  if([MiniVisualNative]::GetForegroundWindow() -ne $hwnd){throw 'Review HWND is not foreground before native enter'}
  Write-Host 'PASS actual owned normal Flutter HWND visible, title and foreground ready'
  [IO.File]::WriteAllText($go,'MINI_VISUAL_GO')
  $deadline.Restart()
  while(!(Test-Path -LiteralPath $ready) -and $deadline.ElapsedMilliseconds -lt 15000){
    if($proc.HasExited){
      $failure=if(Test-Path -LiteralPath $stage){(Get-Content -LiteralPath $stage -Raw).Trim()}else{'unknown'}
      if($failure -notmatch '^[a-z_]{1,60}  [MiniVisualNative]::GetWindowThreadProcessId($hwnd,[ref]$owner)|Out-Null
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
){$failure='unknown'}
      throw "Mini fixture terminated after normal readiness: exit $($proc.ExitCode), stage $failure"
    }
    Start-Sleep -Milliseconds 100
  }
  if(!(Test-Path -LiteralPath $ready)){throw 'Real Mini fixture did not confirm native entry after normal readiness'}
  if((Get-Content -LiteralPath $ready -Raw).Trim() -ne 'MINI_VISUAL_FIXTURE_READY'){throw 'Unexpected Mini fixture readiness marker'}
  $proc.Refresh()
  if($proc.MainWindowHandle -ne $hwnd){throw 'Mini did not preserve the existing native HWND'}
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
