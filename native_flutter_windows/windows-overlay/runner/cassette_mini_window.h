// Future-only single-HWND Win32 Mini Mode. No global hotkeys, overlays,
// extra engine/controller, persistent preferences, or foreground activation calls.
// All methods must run on the owning HWND platform/UI thread.
#pragma once
#include <windows.h>
#include <dwmapi.h>
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <cmath>
#include <optional>
#include <vector>
#include <functional>
#include <utility>

namespace cassette_mini {
struct MiniRect { LONG x,y,width,height; };
inline std::optional<MiniRect> Geometry(const RECT& work,UINT dpi) {
 if(dpi<48||dpi>768)return {};
 const auto w=static_cast<std::int64_t>(work.right)-work.left;
 const auto h=static_cast<std::int64_t>(work.bottom)-work.top;
 // Shared Flutter Share cassette outer painted bounds: 202 x 96 with
 // 18px corner radius, including the 2px outline. Keep its exact aspect.
 const auto minw=MulDiv(240,static_cast<int>(dpi),96);
 const auto minh=MulDiv(114,static_cast<int>(dpi),96);
 if(w<minw||h<minh)return {};
 auto width=(std::min)(w,static_cast<std::int64_t>(MulDiv(280,static_cast<int>(dpi),96)));
 auto height=(width*96+101)/202;
 if(height>h){height=h;width=(height*202)/96;}
 if(width<minw||height<minh)return {};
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
// SetWindowRgn shapes the actual top-level HWND. Pixels outside the cassette
// are absent from the window and hit-test, not a dark painted background.
inline HRGN CassetteRegion(LONG width,LONG height){
 if(width<=0||height<=0)return nullptr;
 const int ellipse_w=MulDiv(width,36,202),ellipse_h=MulDiv(height,36,96);
 if(ellipse_w<=0||ellipse_h<=0)return nullptr;
 return CreateRoundRectRgn(0,0,width,height,ellipse_w,ellipse_h);
}
inline HRGN FittedCassetteRegion(LONG width,LONG height){
 if(width<=0||height<=0)return nullptr;
 LONG art_w=width,art_h=MulDiv(width,96,202);
 if(art_h>height){art_h=height;art_w=MulDiv(height,202,96);}
 if(art_w<=0||art_h<=0)return nullptr;
 const LONG x=(width-art_w)/2,y=(height-art_h)/2;
 return CreateRoundRectRgn(x,y,x+art_w,y+art_h,MulDiv(art_w,36,202),MulDiv(art_h,36,96));
}
inline bool ApplyFittedCassetteRegion(HWND hwnd,LONG width,LONG height){
 HRGN r=FittedCassetteRegion(width,height);
 if(!r)return false;
 if(!SetWindowRgn(hwnd,r,FALSE)){DeleteObject(r);return false;}
 RedrawWindow(hwnd,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN);
 return true;
}
constexpr ULONGLONG kEnterDurationMs=180;
inline MiniRect InterpolateEnter(const RECT& from,const MiniRect& target,ULONGLONG elapsed){
 const double t=static_cast<double>((std::min)(elapsed,kEnterDurationMs))/kEnterDurationMs;
 const double eased=t*t*(3.0-2.0*t);
 auto lerp=[=](LONG a,LONG b){return static_cast<LONG>(std::llround(a+(static_cast<double>(b)-a)*eased));};
 return MiniRect{lerp(from.left,target.x),lerp(from.top,target.y),lerp(from.right-from.left,target.width),lerp(from.bottom-from.top,target.height)};
}
enum class EnterResult { failed, settled, pending };
inline bool SystemAllowsAnimation(){
 BOOL enabled=FALSE;
 return SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION,0,&enabled,0)&&enabled;
}
inline bool ClientMatchesOuter(HWND hwnd,const RECT& outer){
 RECT client{};POINT origin{0,0};
 return GetClientRect(hwnd,&client)&&ClientToScreen(hwnd,&origin)&&
    origin.x==outer.left&&origin.y==outer.top&&
    client.right-client.left==outer.right-outer.left&&
    client.bottom-client.top==outer.bottom-outer.top;
}
inline bool ApplyCassetteRegion(HWND hwnd,LONG width,LONG height){
 HRGN r=CassetteRegion(width,height);
 if(!r)return false;
 if(!SetWindowRgn(hwnd,r,FALSE)){DeleteObject(r);return false;}
 RedrawWindow(hwnd,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN);
 return true; // Windows owns r after success.
}
inline bool HasCassetteRegion(HWND hwnd,LONG width,LONG height){
 HRGN actual=CreateRectRgn(0,0,0,0),want=CassetteRegion(width,height);
 if(!actual||!want){if(actual)DeleteObject(actual);if(want)DeleteObject(want);return false;}
 const bool ok=GetWindowRgn(hwnd,actual)!=ERROR&&EqualRgn(actual,want);
 DeleteObject(actual);DeleteObject(want);return ok;
}
// Snapshot the normal region if one exists. Normal Flutter HWND typically
// has no region; GetWindowRgn returns ERROR in that documented case.
struct RegionSnapshot{
 bool present=false;
 std::vector<BYTE> bytes;
};
inline bool CaptureRegion(HWND hwnd,RegionSnapshot* out){
 HRGN temp=CreateRectRgn(0,0,0,0);if(!temp)return false;
 SetLastError(ERROR_SUCCESS);
 const int type=GetWindowRgn(hwnd,temp);
 if(type==ERROR){const DWORD error=GetLastError();DeleteObject(temp);
  if(error!=ERROR_SUCCESS)return false;out->present=false;out->bytes.clear();return true;}
 const DWORD size=GetRegionData(temp,0,nullptr);
 if(!size||size>16*1024*1024){DeleteObject(temp);return false;}
 out->bytes.resize(size);
 const bool ok=GetRegionData(temp,size,reinterpret_cast<RGNDATA*>(out->bytes.data()))==size;
 DeleteObject(temp);out->present=ok;return ok;
}
inline bool RestoreRegion(HWND hwnd,const RegionSnapshot& value){
 if(!value.present)return SetWindowRgn(hwnd,nullptr,FALSE)!=0;
 if(value.bytes.empty())return false;
 HRGN r=ExtCreateRegion(nullptr,static_cast<DWORD>(value.bytes.size()),
      reinterpret_cast<const RGNDATA*>(value.bytes.data()));
 if(!r)return false;
 if(!SetWindowRgn(hwnd,r,FALSE)){DeleteObject(r);return false;}
 return true;
}
class MiniWindow {
 public:
 explicit MiniWindow(HWND hwnd,std::function<void(const char*)> trace={}):hwnd_(hwnd),trace_(std::move(trace)){}
 bool active()const{return active_;}
 bool pinned()const{return pinned_;}
 bool needs_restore()const{return snapshot_.has_value()&&!deferred_maximize_;}
 // Standalone fixture convenience only. Production posts each phase.
 bool Enter(){auto result=BeginEnter(false);for(int i=0;i<5&&result==EnterResult::pending;++i)result=AdvanceEnter();return result==EnterResult::settled;}
 bool animating()const{return animating_;}
 EnterResult BeginEnter(bool animate){
  if(busy_)return EnterResult::failed;
  if(active_)return CheckMini()?EnterResult::settled:EnterResult::failed;
  if(snapshot_||!Usable()||IsIconic(hwnd_)||!IsWindowVisible(hwnd_)||!Foreground(hwnd_))return EnterResult::failed;
  Trace("review_snapshot_start");
  Snapshot snap;
  if(!GetWindowPlacement(hwnd_,&snap.placement)||!GetLong(hwnd_,GWL_STYLE,&snap.style)||
     !GetLong(hwnd_,GWL_EXSTYLE,&snap.exstyle)||!GetWindowRect(hwnd_,&snap.outer)||!CaptureRegion(hwnd_,&snap.region))return EnterResult::failed;
  if((snap.style&WS_CHILD)!=0)return EnterResult::failed;
  snap.maximized=IsZoomed(hwnd_)!=FALSE;snap.topmost=(snap.exstyle&WS_EX_TOPMOST)!=0;
  const auto monitor=MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  RECT work{};const UINT dpi=GetDpiForWindow(hwnd_);
  if(!Work(monitor,&work))return EnterResult::failed;
  const auto geometry=Geometry(work,dpi);if(!geometry)return EnterResult::failed;
  snapshot_=snap;busy_=true;active_=true;pinned_=false;monitor_=monitor;
  // Broad min/max transition is active BEFORE any style/frame calls.
  animating_=true;transition_start_=snap.outer;transition_monitor_=monitor;
  transition_dpi_=dpi;transition_work_=work;transition_target_=*geometry;
  transition_motion_=animate&&!snap.maximized;transition_first_frame_=true;
  transition_final_frame_=false;transition_tick_=0;transition_phase_=TransitionPhase::prepare;
  Trace("review_snapshot_ready");return EnterResult::pending;
 }
 EnterResult AdvanceEnter(){
  if(!animating_)return EnterResult::failed;
  RECT current_work{};
  if(!Usable()||IsIconic(hwnd_)||!Foreground(hwnd_)||GetDpiForWindow(hwnd_)!=transition_dpi_||
     !Work(transition_monitor_,&current_work)||!EqualRect(&current_work,&transition_work_))return FailEnter();
  bool ok=false;
  if(transition_phase_==TransitionPhase::prepare){
   Trace("review_style_start");
   if(snapshot_&&snapshot_->maximized){ShowWindow(hwnd_,SW_RESTORE);if(IsZoomed(hwnd_)||IsIconic(hwnd_)||!Foreground(hwnd_))return FailEnter();}
   adjusting_=true;ok=ApplyMiniStyle()&&SetWindowRgn(hwnd_,nullptr,FALSE)!=0;adjusting_=false;
   if(!ok)return FailEnter();
   transition_phase_=TransitionPhase::position;Trace("review_style_ready");return EnterResult::pending;
  }
  if(transition_phase_==TransitionPhase::position){
   const auto elapsed=transition_tick_?GetTickCount64()-transition_tick_:0;
   const bool first=transition_first_frame_;
   transition_final_frame_=!transition_motion_||(!first&&elapsed>=kEnterDurationMs);
   const auto next=transition_final_frame_?transition_target_:InterpolateEnter(transition_start_,transition_target_,elapsed);
   Trace("review_position_start");adjusting_=true;
   ok=SetMiniPosition(next.x,next.y,next.width,next.height,first);adjusting_=false;
   if(!ok)return FailEnter();
   RECT actual{};if(!GetWindowRect(hwnd_,&actual)||!ClientMatchesOuter(hwnd_,actual))return FailEnter();
   if(transition_final_frame_){
    auto close=[](LONG a,LONG b){return std::abs(static_cast<long long>(a)-b)<=3;};
    if(!Fits(actual,transition_work_)||!close(actual.left,next.x)||!close(actual.top,next.y)||
       !close(actual.right-actual.left,next.width)||!close(actual.bottom-actual.top,next.height))return FailEnter();
   }
   transition_phase_=TransitionPhase::region;Trace("review_position_ready");return EnterResult::pending;
  }
  if(transition_phase_==TransitionPhase::region){
   Trace("review_region_start");RECT actual{};adjusting_=true;
   ok=GetWindowRect(hwnd_,&actual)&&ClientMatchesOuter(hwnd_,actual);
   if(ok){const LONG width=actual.right-actual.left,height=actual.bottom-actual.top;
    ok=transition_final_frame_?ApplyCassetteRegion(hwnd_,width,height):ApplyFittedCassetteRegion(hwnd_,width,height);}
   adjusting_=false;if(!ok)return FailEnter();Trace("review_region_ready");
   if(transition_final_frame_)transition_phase_=TransitionPhase::verify;
   else{if(transition_first_frame_){transition_tick_=GetTickCount64();transition_first_frame_=false;}transition_phase_=TransitionPhase::position;}
   return EnterResult::pending;
  }
  if(transition_phase_==TransitionPhase::verify){
   if(!CheckMini()||!Foreground(hwnd_))return FailEnter();
   animating_=false;busy_=false;monitor_=transition_monitor_;Trace("review_verify_ready");return EnterResult::settled;
  }
  return FailEnter();
 }
 bool CancelEnter(){if(!animating_)return !active_;animating_=false;busy_=false;Trace("review_rollback");return Restore(false);}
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
  if(animating_){auto info=reinterpret_cast<MINMAXINFO*>(lparam);info->ptMinTrackSize.x=1;info->ptMinTrackSize.y=1;info->ptMaxTrackSize.x=(std::max)(info->ptMaxTrackSize.x,transition_start_.right-transition_start_.left);info->ptMaxTrackSize.y=(std::max)(info->ptMaxTrackSize.y,transition_start_.bottom-transition_start_.top);return true;}
  RECT work{};auto monitor=MonitorFromWindow(hwnd_,MONITOR_DEFAULTTONEAREST);
  auto dpi=GetDpiForWindow(hwnd_);
  if(!Work(monitor,&work))return false;
  auto rect=Geometry(work,dpi);if(!rect)return false;
  auto info=reinterpret_cast<MINMAXINFO*>(lparam);
  info->ptMinTrackSize.x=(std::min)(rect->width,static_cast<LONG>(MulDiv(240,static_cast<int>(dpi),96)));
  info->ptMinTrackSize.y=(std::min)(rect->height,static_cast<LONG>(MulDiv(114,static_cast<int>(dpi),96)));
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
 void Shutdown(){snapshot_.reset();active_=false;deferred_maximize_=false;animating_=false;busy_=false;}
 private:
 struct Snapshot{
  WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
  LONG_PTR style=0,exstyle=0;RECT outer{};RegionSnapshot region;
  bool maximized=false,topmost=false;
 };
 HWND hwnd_=nullptr;
 std::function<void(const char*)> trace_;
 void Trace(const char* label)const noexcept{if(trace_)try{trace_(label);}catch(...){}}
 EnterResult FailEnter(){CancelEnter();return EnterResult::failed;}
 enum class TransitionPhase {prepare,position,region,verify};
 TransitionPhase transition_phase_=TransitionPhase::prepare;
 bool transition_motion_=false,transition_first_frame_=true,transition_final_frame_=false;
 std::optional<Snapshot> snapshot_;
 HMONITOR monitor_=nullptr;
 bool active_=false,pinned_=false,busy_=false,adjusting_=false,deferred_maximize_=false,animating_=false;
 ULONGLONG transition_tick_=0;
 HMONITOR transition_monitor_=nullptr;UINT transition_dpi_=96;
 RECT transition_start_{},transition_work_{};MiniRect transition_target_{};
 bool Usable()const{return IsWindow(hwnd_)&&GetWindowThreadProcessId(hwnd_,nullptr)==GetCurrentThreadId();}
 bool ApplyMiniStyle(){
  if(!snapshot_)return false;
  auto style=(snapshot_->style&~static_cast<LONG_PTR>(WS_CAPTION|WS_THICKFRAME|WS_MAXIMIZEBOX|WS_MINIMIZEBOX|WS_SYSMENU|WS_MAXIMIZE|WS_MINIMIZE))|static_cast<LONG_PTR>(WS_POPUP);
  // Keep original taskbar/Alt-Tab exstyle, except topmost controlled explicitly.
  LONG_PTR current_ex=0;if(!GetLong(hwnd_,GWL_EXSTYLE,&current_ex))return false;
  auto ex=snapshot_->exstyle&~static_cast<LONG_PTR>(WS_EX_TOPMOST|WS_EX_CLIENTEDGE|WS_EX_WINDOWEDGE|WS_EX_STATICEDGE|WS_EX_DLGMODALFRAME);
  // WS_EX_TOPMOST is controlled only by SetWindowPos, not style writes.
  ex|=current_ex&WS_EX_TOPMOST;
  return SetLong(hwnd_,GWL_STYLE,style)&&SetLong(hwnd_,GWL_EXSTYLE,ex);
 }
 bool SetMiniPosition(LONG x,LONG y,LONG width,LONG height,bool frame_changed){
  LONG_PTR ex=0;if(!GetLong(hwnd_,GWL_EXSTYLE,&ex))return false;
  const bool current_topmost=(ex&WS_EX_TOPMOST)!=0;
  const bool z_change=current_topmost!=pinned_;
  const UINT flags=SWP_NOACTIVATE|SWP_NOOWNERZORDER|(frame_changed?SWP_FRAMECHANGED:0)|(z_change?0:SWP_NOZORDER);
  return SetWindowPos(hwnd_,z_change?(pinned_?HWND_TOPMOST:HWND_NOTOPMOST):nullptr,x,y,width,height,flags)!=FALSE;
 }
 bool Place(HMONITOR monitor,UINT dpi,bool frame_changed){
  RECT work{};if(!Work(monitor,&work))return false;
  auto desired=Geometry(work,dpi);if(!desired)return false;
  if(IsIconic(hwnd_)){monitor_=monitor;return true;}
  const auto r=*desired;
  adjusting_=true;
  // Never wait for the compositor/next Present on Flutter's platform thread.
  // Microsoft documents DwmFlush as blocking until outstanding DirectX surface
  // updates present; Flutter needs this same thread for resize/frame handling.
  // A borderless client uses exactly its Win32 outer bounds; the region,
  // geometry and hit-test can be verified synchronously without a DWM wait.
  bool ok=SetWindowRgn(hwnd_,nullptr,FALSE)!=0;
  if(ok)ok=SetMiniPosition(r.x,r.y,r.width,r.height,frame_changed);
  RECT outer{};
  if(ok){
   constexpr LONG tolerance=3;
   auto within_tolerance=[&](LONG a,LONG b){return std::abs(static_cast<long long>(a)-b)<=tolerance;};
   ok=GetWindowRect(hwnd_,&outer)&&ClientMatchesOuter(hwnd_,outer)&&Fits(outer,work)&&
      within_tolerance(outer.left,r.x)&&within_tolerance(outer.top,r.y)&&
      within_tolerance(outer.right-outer.left,r.width)&&within_tolerance(outer.bottom-outer.top,r.height);
  }
  if(ok)ok=ApplyCassetteRegion(hwnd_,outer.right-outer.left,outer.bottom-outer.top)&&
      HasCassetteRegion(hwnd_,outer.right-outer.left,outer.bottom-outer.top);
  if(ok)monitor_=monitor;adjusting_=false;return ok;
 }
 bool CheckMini()const{
  LONG_PTR style=0,ex=0;RECT outer{};
  return GetWindowRect(hwnd_,&outer)&&HasCassetteRegion(hwnd_,outer.right-outer.left,outer.bottom-outer.top)&&!IsIconic(hwnd_)&&!IsZoomed(hwnd_)&&GetLong(hwnd_,GWL_STYLE,&style)&&GetLong(hwnd_,GWL_EXSTYLE,&ex)&&
    !(style&(WS_CAPTION|WS_THICKFRAME|WS_MAXIMIZEBOX|WS_MINIMIZEBOX))&&
    ((ex&WS_EX_TOPMOST)!=0)==pinned_;
 }
 bool ApplyNormal(const Snapshot& old,bool defer_max,bool inactive,bool keep_iconic=false){
  // Remove the mini-only region before restoring original framed geometry.
  if(!RestoreRegion(hwnd_,old.region))return false;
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
