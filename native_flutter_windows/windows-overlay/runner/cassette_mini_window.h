// Future-only single-HWND Win32 Mini Mode. No global hotkeys, overlays,
// extra engine/controller, persistent preferences, or foreground activation calls.
// All methods must run on the owning HWND platform/UI thread.
#pragma once
#include <windows.h>
#include <dwmapi.h>
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <optional>

namespace cassette_mini {
struct MiniRect { LONG x,y,width,height; };
inline std::optional<MiniRect> Geometry(const RECT& work,UINT dpi) {
 if(dpi<48||dpi>768)return {};
 const auto w=static_cast<std::int64_t>(work.right)-work.left;
 const auto h=static_cast<std::int64_t>(work.bottom)-work.top;
 const auto minw=MulDiv(240,static_cast<int>(dpi),96);
 const auto minh=MulDiv(70,static_cast<int>(dpi),96);
 if(w<minw||h<minh)return {};
 const auto width=(std::min)(w,static_cast<std::int64_t>(MulDiv(340,static_cast<int>(dpi),96)));
 const auto height=(std::min)(h,static_cast<std::int64_t>(MulDiv(84,static_cast<int>(dpi),96)));
 const auto margin=(std::min)(h-height,static_cast<std::int64_t>(MulDiv(14,static_cast<int>(dpi),96)));
 return MiniRect{static_cast<LONG>(work.left+(w-width)/2),
                 static_cast<LONG>(work.top+margin),
                 static_cast<LONG>(width),static_cast<LONG>(height)};
}
inline bool GetLong(HWND hwnd,int which,LONG_PTR* out){
 SetLastError(ERROR_SUCCESS);auto value=GetWindowLongPtrW(hwnd,which);
 if(value==0&&GetLastError()!=ERROR_SUCCESS)return false;*out=value;return true;
}
inline bool SetLong(HWND hwnd,int which,LONG_PTR value){
 SetLastError(ERROR_SUCCESS);auto before=SetWindowLongPtrW(hwnd,which,value);
 return before!=0||GetLastError()==ERROR_SUCCESS;
}
inline bool Foreground(HWND hwnd){
 HWND active=GetForegroundWindow();
 return active&&(active==hwnd||GetAncestor(active,GA_ROOT)==hwnd);
}
inline bool Work(HMONITOR monitor,RECT* rect){
 MONITORINFO info{};info.cbSize=sizeof(info);
 if(!monitor||!GetMonitorInfoW(monitor,&info))return false;
 *rect=info.rcWork;return true;
}
inline bool Visible(HWND hwnd,RECT* rect){
 if(!GetWindowRect(hwnd,rect))return false;
 RECT frame{};
 if(SUCCEEDED(DwmGetWindowAttribute(hwnd,DWMWA_EXTENDED_FRAME_BOUNDS,&frame,sizeof(frame)))&&
    frame.right>frame.left&&frame.bottom>frame.top)*rect=frame;
 return true;
}
inline bool Fits(const RECT& r,const RECT& w){
 return r.right>r.left&&r.bottom>r.top&&r.left>=w.left&&r.top>=w.top&&r.right<=w.right&&r.bottom<=w.bottom;
}
class MiniWindow {
 public:
 explicit MiniWindow(HWND hwnd):hwnd_(hwnd){}
 bool active()const{return active_;}
 bool pinned()const{return pinned_;}
 bool needs_restore()const{return snapshot_.has_value()&&!deferred_maximize_;}
 bool Enter(){
  if(busy_)return false;
  if(active_)return CheckMini();
  if(snapshot_||!Usable()||IsIconic(hwnd_)||!IsWindowVisible(hwnd_)||!Foreground(hwnd_))return false;
  Snapshot snap;
  if(!GetWindowPlacement(hwnd_,&snap.placement)||!GetLong(hwnd_,GWL_STYLE,&snap.style)||
     !GetLong(hwnd_,GWL_EXSTYLE,&snap.exstyle)||!GetWindowRect(hwnd_,&snap.outer))return false;
  if((snap.style&WS_CHILD)!=0)return false;
  snap.maximized=IsZoomed(hwnd_)!=FALSE;
  snap.topmost=(snap.exstyle&WS_EX_TOPMOST)!=0;
  const auto monitor=MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  RECT work{};const UINT dpi=GetDpiForWindow(hwnd_);
  if(!Work(monitor,&work)||!Geometry(work,dpi))return false;
  snapshot_=snap;busy_=true;active_=true;pinned_=false;monitor_=monitor;
  bool ok=true;
  if(snap.maximized){
   // Explicit entry from an already foreground window. Restore first so saved
   // maximized placement remains meaningful; never activate a background window.
   ShowWindow(hwnd_,SW_RESTORE);
   ok=!IsZoomed(hwnd_)&&!IsIconic(hwnd_)&&Foreground(hwnd_);
  }
  if(ok)ok=ApplyMiniStyle()&&Place(monitor,dpi,true)&&CheckMini();
  busy_=false;
  if(ok)return true;
  // Entry failed. Roll back the original placement/styles, retaining snapshot
  // for retry if a Win32 failure prevents a complete rollback.
  Restore(true);
  return false;
 }
 bool Pin(bool pin){
  if(!active_||busy_||!Usable()||IsIconic(hwnd_))return false;
  if(pinned_==pin)return true;
  const auto old=pinned_;
  if(!SetWindowPos(hwnd_,pin?HWND_TOPMOST:HWND_NOTOPMOST,0,0,0,0,
      SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE|SWP_NOOWNERZORDER))return false;
  LONG_PTR ex=0;
  if(!GetLong(hwnd_,GWL_EXSTYLE,&ex)||((ex&WS_EX_TOPMOST)!=0)!=pin){
   SetWindowPos(hwnd_,old?HWND_TOPMOST:HWND_NOTOPMOST,0,0,0,0,
      SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE|SWP_NOOWNERZORDER);
   return false;
  }
  pinned_=pin;return true;
 }
 bool Restore(bool user_initiated){
  if(busy_||!Usable())return false;
  if(!snapshot_)return !active_;
  if(deferred_maximize_&&!active_){
   // Normal view is already visible; a subsequent activation completes max state.
   if(Foreground(hwnd_))return FinishDeferred();
   return true;
  }
  const bool old_pin=pinned_;
  const auto monitor=MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  const bool foreground=Foreground(hwnd_);
  const bool should_defer=snapshot_->maximized&&!foreground;
  const bool keep_iconic=!user_initiated&&!foreground&&IsIconic(hwnd_);
  busy_=true;
  // Disable mini min-track rule during original style/placement restore.
  active_=false;
  bool ok=ApplyNormal(*snapshot_,should_defer,!foreground,keep_iconic);
  // A user can restore from a nonfocused taskbar request, but userInitiated
  // must never be interpreted as permission to force another app out of focus.
  if(ok&&!foreground&&Foreground(hwnd_))ok=false;
  if(ok){
   pinned_=false;
   deferred_maximize_=should_defer;
   if(!deferred_maximize_)snapshot_.reset();
   busy_=false;return true;
  }
  // Failed restore: restore mini safely if possible, preserve old snapshot so
  // explicit Restore can retry; never claim exact restore after API failure.
  active_=true;pinned_=old_pin;
  ApplyMiniStyle();Place(monitor,GetDpiForWindow(hwnd_),true);
  busy_=false;return false;
 }
 // Called *after Flutter receives WM_DPICHANGED*; prevents patched normal
 // base runner geometry from expanding mini to its normal minimum.
 bool DpiChanged(WPARAM wparam,LPARAM lparam){
  if(!active_)return false;
  if(busy_||adjusting_||IsIconic(hwnd_))return true;
  auto suggested=reinterpret_cast<const RECT*>(lparam);
  auto monitor=suggested?MonitorFromRect(suggested,MONITOR_DEFAULTTONEAREST):MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  auto dpi=static_cast<UINT>(LOWORD(wparam));if(!dpi)dpi=GetDpiForWindow(hwnd_);
  if(!Place(monitor,dpi,false)){ // on invalid topology, restore rather than leave offscreen.
   (void)Restore(false);
  }
  return true;
 }
 bool MinMax(LPARAM lparam)const{
  if(!active_||!lparam)return false;
  RECT work{};auto monitor=MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  auto dpi=GetDpiForWindow(hwnd_);
  if(!Work(monitor,&work))return false;
  auto rect=Geometry(work,dpi);if(!rect)return false;
  auto info=reinterpret_cast<MINMAXINFO*>(lparam);
  info->ptMinTrackSize.x=(std::min)(rect->width,static_cast<LONG>(MulDiv(240,static_cast<int>(dpi),96)));
  info->ptMinTrackSize.y=(std::min)(rect->height,static_cast<LONG>(MulDiv(70,static_cast<int>(dpi),96)));
  // Borderless mini cannot be interactively enlarged; normal track constraints
  // are untouched as soon as active_ clears during restore.
  info->ptMaxTrackSize.x=rect->width;
  info->ptMaxTrackSize.y=rect->height;return true;
 }
 // On topology/workarea changes or resume from minimized, re-anchor to nearest
 // current workarea using current DPI. Returns true if it restored normal.
 bool EnvironmentChanged(bool force){
  if(!active_||busy_||adjusting_||IsIconic(hwnd_)||!IsWindowVisible(hwnd_))return false;
  auto monitor=MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  if(!force&&monitor==monitor_)return false;
  if(Place(monitor,GetDpiForWindow(hwnd_),false))return false;
  return Restore(false);
 }
 bool Activated(WPARAM wparam){
  if(LOWORD(wparam)!=WA_INACTIVE&&deferred_maximize_&&!busy_&&Foreground(hwnd_))
   return FinishDeferred();
  return false;
 }
 void Shutdown(){snapshot_.reset();active_=false;deferred_maximize_=false;}
 private:
 struct Snapshot{
  WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
  LONG_PTR style=0,exstyle=0;RECT outer{};
  bool maximized=false,topmost=false;
 };
 HWND hwnd_=nullptr;
 std::optional<Snapshot> snapshot_;
 HMONITOR monitor_=nullptr;
 bool active_=false,pinned_=false,busy_=false,adjusting_=false,deferred_maximize_=false;
 bool Usable()const{return IsWindow(hwnd_)&&GetWindowThreadProcessId(hwnd_,nullptr)==GetCurrentThreadId();}
 bool ApplyMiniStyle(){
  if(!snapshot_)return false;
  auto style=(snapshot_->style&~static_cast<LONG_PTR>(WS_CAPTION|WS_THICKFRAME|WS_MAXIMIZEBOX|WS_MINIMIZEBOX|WS_SYSMENU|WS_MAXIMIZE|WS_MINIMIZE))|static_cast<LONG_PTR>(WS_POPUP);
  // Keep original taskbar/Alt-Tab exstyle, except topmost controlled explicitly.
  const auto ex=snapshot_->exstyle&~static_cast<LONG_PTR>(WS_EX_TOPMOST);
  return SetLong(hwnd_,GWL_STYLE,style)&&SetLong(hwnd_,GWL_EXSTYLE,ex);
 }
 bool Place(HMONITOR monitor,UINT dpi,bool frame_changed){
  RECT work{};if(!Work(monitor,&work))return false;
  auto desired=Geometry(work,dpi);if(!desired)return false;
  if(IsIconic(hwnd_)){monitor_=monitor;return true;}
  const auto r=*desired;
  adjusting_=true;
  UINT flags=SWP_NOACTIVATE|SWP_NOOWNERZORDER;
  if(frame_changed)flags|=SWP_FRAMECHANGED;
  else flags|=SWP_NOZORDER;
  bool ok=SetWindowPos(hwnd_,frame_changed?(pinned_?HWND_TOPMOST:HWND_NOTOPMOST):nullptr,
     r.x,r.y,r.width,r.height,flags)!=FALSE;
  if(ok){
   // DWM visible frame can differ from outer rect by invisible borders.
   DwmFlush();
   RECT outer{},visible{};
   if(!GetWindowRect(hwnd_,&outer)||!Visible(hwnd_,&visible))ok=false;
   if(ok){
    const LONG ml=visible.left-outer.left,mt=visible.top-outer.top;
    const LONG mr=outer.right-visible.right,mb=outer.bottom-visible.bottom;
    if(ml||mt||mr||mb){
     ok=SetWindowPos(hwnd_,nullptr,r.x-ml,r.y-mt,r.width+ml+mr,r.height+mt+mb,
      SWP_NOACTIVATE|SWP_NOZORDER|SWP_NOOWNERZORDER)!=FALSE;
     if(ok){DwmFlush();ok=Visible(hwnd_,&visible);}
    }
    if(ok){
     // Refuse nominal success if composition/OS constrained geometry outside target.
     constexpr LONG tolerance=3;
     auto within_tolerance=[&](LONG a,LONG b){return std::abs(static_cast<long long>(a)-b)<=tolerance;};
     ok=Fits(visible,work)&&within_tolerance(visible.right-visible.left,r.width)&&within_tolerance(visible.bottom-visible.top,r.height)&&
       within_tolerance(visible.left,r.x)&&within_tolerance(visible.top,r.y);
    }
   }
  }
  if(ok)monitor_=monitor;adjusting_=false;return ok;
 }
 bool CheckMini()const{
  LONG_PTR style=0,ex=0;
  return !IsIconic(hwnd_)&&!IsZoomed(hwnd_)&&GetLong(hwnd_,GWL_STYLE,&style)&&GetLong(hwnd_,GWL_EXSTYLE,&ex)&&
    !(style&(WS_CAPTION|WS_THICKFRAME|WS_MAXIMIZEBOX|WS_MINIMIZEBOX))&&
    ((ex&WS_EX_TOPMOST)!=0)==pinned_;
 }
 bool ApplyNormal(const Snapshot& old,bool defer_max,bool inactive,bool keep_iconic=false){
  auto style=old.style;
  if(defer_max)style&=~static_cast<LONG_PTR>(WS_MAXIMIZE|WS_MINIMIZE);
  if(!SetLong(hwnd_,GWL_STYLE,style)||!SetLong(hwnd_,GWL_EXSTYLE,old.exstyle))return false;
  auto placement=old.placement;
  if(inactive){
   // Workspace-relative placement is restored through SetWindowPlacement,
   // not by treating rcNormalPosition as screen geometry.
   placement.showCmd=keep_iconic?SW_SHOWMINNOACTIVE:SW_SHOWNOACTIVATE;
   if(defer_max)placement.flags=0;
  }
  if(!SetWindowPlacement(hwnd_,&placement))return false;
  if(!SetWindowPos(hwnd_,old.topmost?HWND_TOPMOST:HWND_NOTOPMOST,0,0,0,0,
    SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE|SWP_NOOWNERZORDER|SWP_FRAMECHANGED))return false;
  LONG_PTR check_style=0,check_ex=0;
  if(!GetLong(hwnd_,GWL_STYLE,&check_style)||!GetLong(hwnd_,GWL_EXSTYLE,&check_ex))return false;
  // Runtime show-state bits differ for a deferred-maximize inactive restore.
  const auto state_bits=static_cast<LONG_PTR>(WS_MAXIMIZE|WS_MINIMIZE|WS_VISIBLE);
  if((check_style&~state_bits)!=(old.style&~state_bits)||check_ex!=old.exstyle)return false;
  if(!defer_max&&old.maximized&&!IsZoomed(hwnd_))return false;
  if(defer_max&&IsZoomed(hwnd_))return false;
  // If a saved monitor disappeared, SetWindowPlacement performs workspace
  // correction. Never blindly write snapshot.outer (screen coords) over that correction.
  if(keep_iconic)return IsIconic(hwnd_)!=FALSE;
  RECT visible{},work{};
  if(!Visible(hwnd_,&visible)||!Work(MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST),&work))return false;
  // A maximized visible frame is normally inset by DWM; do not change normal
  // user-selected off-edge placement unless the entire window is inaccessible.
  if(visible.right<=work.left||visible.left>=work.right||visible.bottom<=work.top||visible.top>=work.bottom)return false;
  return true;
 }
 bool FinishDeferred(){
  if(!snapshot_||!deferred_maximize_||busy_||!Foreground(hwnd_))return false;
  busy_=true;const bool ok=ApplyNormal(*snapshot_,false,false);
  if(ok){deferred_maximize_=false;snapshot_.reset();}
  busy_=false;return ok;
 }
};
} // namespace cassette_mini
