// FUTURE diagnostic only. Run on disposable interactive Windows CI/VM, not
// the user's desktop automatically. No Flutter engine; checks actual Win32
// primitives. Real Flutter HWND + native data-channel test remains mandatory.
#include "../windows-overlay/runner/cassette_mini_window.h"
#include <iostream>
#include <stdexcept>

using namespace cassette_mini;
namespace{
MiniWindow* mini=nullptr;
HWND subject=nullptr;
void Require(bool v,const char* name){if(!v)throw std::runtime_error(name);std::cout<<"PASS "<<name<<std::endl;}
bool RectSame(const RECT& a,const RECT& b){
 return a.left==b.left&&a.top==b.top&&a.right==b.right&&a.bottom==b.bottom;
}
void Pump(){MSG msg;while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)){TranslateMessage(&msg);DispatchMessageW(&msg);}}
LRESULT CALLBACK Proc(HWND w,UINT m,WPARAM wp,LPARAM lp){
 if(mini&&w==subject){
  if(m==WM_GETMINMAXINFO&&mini->MinMax(lp))return 0;
  if(m==WM_DPICHANGED&&mini->DpiChanged(wp,lp))return 0;
  if(m==WM_ACTIVATE)mini->Activated(wp);
  if(m==WM_DISPLAYCHANGE||m==WM_SETTINGCHANGE)mini->EnvironmentChanged(true);
  if(m==WM_WINDOWPOSCHANGED)mini->EnvironmentChanged(false);
 }
 return DefWindowProcW(w,m,wp,lp);
}
WINDOWPLACEMENT Placement(HWND w){WINDOWPLACEMENT p{sizeof(p)};Require(GetWindowPlacement(w,&p)!=FALSE,"capture placement");return p;}
LONG_PTR Style(HWND w,int idx){LONG_PTR v=0;Require(GetLong(w,idx,&v),"read style");return v;}
void Focus(HWND w){
 // This is the isolated TEST harness's deliberate focus setup only. Production
 // MiniWindow never calls SetForegroundWindow. If interactive focus unavailable,
 // stop: don't fake proof of no focus theft.
 ShowWindow(w,SW_SHOWNORMAL);SetForegroundWindow(w);Pump();
 Require(Foreground(w),"interactive test foreground available");
}
void TestGeometry(){
 RECT negative{-1600,40,0,900};
 auto a=Geometry(negative,96),b=Geometry(negative,120),c=Geometry(negative,144),d=Geometry(negative,192);
 Require(a&&a->width==280&&a->height==133&&a->y==54,"100 percent signed monitor geometry");
 Require(b&&b->width==350&&b->height==166&&b->x<0,"125 percent DPI");
 Require(c&&c->width==420&&c->height==200,"150 percent DPI");
 Require(d&&d->width==560&&d->height==266,"200 percent DPI");
 RECT tiny{0,0,200,60};
 Require(!Geometry(tiny,96),"too small work area fails safely");
 RECT narrow{-260,0,0,150};
 auto e=Geometry(narrow,96);
 Require(e&&e->width==260&&e->height==124&&e->y==14,"small permitted work area clamped");
}
}
int main(){
 HWND dummy=nullptr;
 try{
  TestGeometry();
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  WNDCLASSW wc{};wc.lpfnWndProc=Proc;wc.hInstance=GetModuleHandleW(nullptr);wc.lpszClassName=L"CassetteMiniNativeReview";
  Require(RegisterClassW(&wc)!=0,"register Win32 diagnostic");
  subject=CreateWindowExW(WS_EX_APPWINDOW,wc.lpszClassName,L"Cassette Mini Review",WS_OVERLAPPEDWINDOW,
    CW_USEDEFAULT,CW_USEDEFAULT,900,620,nullptr,nullptr,wc.hInstance,nullptr);
  dummy=CreateWindowExW(WS_EX_APPWINDOW,wc.lpszClassName,L"Distinct foreground sentinel",WS_OVERLAPPEDWINDOW,
    CW_USEDEFAULT,CW_USEDEFAULT,480,320,nullptr,nullptr,wc.hInstance,nullptr);
  Require(subject&&dummy,"two real diagnostic HWNDs only");
  MiniWindow mode(subject);mini=&mode;
  Focus(subject);
  RECT work{};Require(Work(MonitorFromWindow(subject,MONITOR_DEFAULTTONEAREST),&work),"monitor work area");
  LONG width=(std::min)(900L,work.right-work.left),height=(std::min)(620L,work.bottom-work.top);
  Require(SetWindowPos(subject,nullptr,work.left+20,work.top+20,width-40,height-40,SWP_NOZORDER|SWP_NOACTIVATE)!=FALSE,"user resized window setup");
  Pump();
  auto normal=Placement(subject);auto style=Style(subject,GWL_STYLE),ex=Style(subject,GWL_EXSTYLE);
  // One actual native trajectory, no mock timing. The review harness explicitly
  // requests animation independent of host accessibility settings; production
  // channel always checks SystemAllowsAnimation and Flutter reduceMotion.
  auto state=mode.BeginEnter(true);
  Require(state==EnterResult::pending&&mode.animating(),"actual asynchronous mini shrink started");
  LONG previous_w=0,previous_h=0;unsigned distinct=0;const auto begin=GetTickCount64();
  while(state==EnterResult::pending&&GetTickCount64()-begin<1000){
   Pump();Sleep(15);state=mode.AdvanceEnter();Pump();
   RECT stepped{};Require(GetWindowRect(subject,&stepped)!=FALSE,"observe actual intermediate HWND bounds");
   const LONG width_now=stepped.right-stepped.left,height_now=stepped.bottom-stepped.top;
   if(previous_w&&width_now!=previous_w&&height_now!=previous_h){Require(width_now<=previous_w&&height_now<=previous_h,"native shrink steps monotonically");++distinct;}
   previous_w=width_now;previous_h=height_now;
   Require(Foreground(subject),"native shrink did not change foreground");
  }
  Require(state==EnterResult::settled&&distinct>=2&&GetTickCount64()-begin>=kEnterDurationMs&&mode.active()&&!mode.pinned(),"real bounded multi-step mini shrink and settle");
  std::cout<<"Observed "<<distinct<<" distinct native size steps over "<<GetTickCount64()-begin<<" ms"<<std::endl;
  Require((Style(subject,GWL_EXSTYLE)&WS_EX_TOPMOST)==0,"default no topmost");
  RECT frame{};Require(Visible(subject,&frame)&&Fits(frame,work),"mini inside work area");
  RECT outer{};Require(GetWindowRect(subject,&outer)&&ClientMatchesOuter(subject,outer),"mini art exactly fills borderless client");
  const LONG mw=outer.right-outer.left,mh=outer.bottom-outer.top;
  Require(HasCassetteRegion(subject,mw,mh),"native window region equals shared cassette silhouette");
  HRGN observed=CreateRectRgn(0,0,0,0);Require(observed&&GetWindowRgn(subject,observed)!=ERROR,"real native region present");
  Require(!PtInRegion(observed,0,0)&&!PtInRegion(observed,mw-1,0)&&!PtInRegion(observed,0,mh-1)&&!PtInRegion(observed,mw-1,mh-1)&&PtInRegion(observed,mw/2,mh/2),"transparent outside corners and solid cassette center");DeleteObject(observed);
  Require(mode.Pin(true)&&(Style(subject,GWL_EXSTYLE)&WS_EX_TOPMOST)!=0,"explicit pin");
  Require(mode.Pin(false)&&(Style(subject,GWL_EXSTYLE)&WS_EX_TOPMOST)==0,"explicit unpin");
  // While dummy owns foreground, automatic completion must restore without
  // activating subject; original normal placement and style stay exact.
  Focus(dummy);auto before=GetForegroundWindow();
  Require(mode.Restore(false)&&!mode.active(),"automatic restore normal");
  Pump();Require(GetForegroundWindow()==before,"no foreground theft on automatic restore");
  auto after=Placement(subject);
  Require(RectSame(after.rcNormalPosition,normal.rcNormalPosition),"exact normal workspace placement restored");
  Require(Style(subject,GWL_STYLE)==style&&Style(subject,GWL_EXSTYLE)==ex,"exact original normal style/exstyle restored");
  RegionSnapshot normal_region;Require(CaptureRegion(subject,&normal_region)&&!normal_region.present,"normal window region fully removed after restore");
  Require(mode.Restore(false),"idempotent restore");
  // Abort a pending transition and verify no old timer/state mutates restored HWND.
  Focus(subject);normal=Placement(subject);
  Require(mode.BeginEnter(true)==EnterResult::pending,"second animated entry starts");
  Sleep(20);Require(mode.AdvanceEnter()==EnterResult::pending,"second entry intermediate step");
  Require(mode.CancelEnter()&&!mode.animating()&&!mode.active(),"cancel pending native shrink restores normal");
  Require(mode.AdvanceEnter()==EnterResult::failed&&RectSame(normal.rcNormalPosition,Placement(subject).rcNormalPosition),"stale animation cannot mutate restored geometry");
  // Previous topmost is restored; mini default is still unpinned.
  Focus(subject);
  Require(SetWindowPos(subject,HWND_TOPMOST,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE)!=FALSE,"original topmost setup");
  Require(mode.Enter()&&!mode.pinned()&&(Style(subject,GWL_EXSTYLE)&WS_EX_TOPMOST)==0,"original topmost not forced in mini");
  Require(mode.Restore(true)&&(Style(subject,GWL_EXSTYLE)&WS_EX_TOPMOST)!=0,"original topmost restored");
  Require(SetWindowPos(subject,HWND_NOTOPMOST,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE)!=FALSE,"reset diagnostic topmost");
  // Maximize before mini. Restoring while other app focused must defer maximize
  // until the subject is genuinely activated by the user/test.
  Focus(subject);ShowWindow(subject,SW_MAXIMIZE);Pump();
  Require(IsZoomed(subject)!=FALSE,"original maximized setup");
  Require(mode.Enter()&&!IsZoomed(subject),"mini from maximized");
  Focus(dummy);before=GetForegroundWindow();
  Require(mode.Restore(false)&&!mode.active()&&!IsZoomed(subject),"inactive maximize restore deferred");
  Pump();Require(GetForegroundWindow()==before,"deferred maximize no foreground theft");
  // Focus uses SW_SHOWNORMAL then genuine activation; WM_ACTIVATE finishes saved maximize.
  Focus(subject);mode.Activated(MAKEWPARAM(WA_ACTIVE,0));Pump();
  Require(IsZoomed(subject)!=FALSE,"deferred maximize completed after activation");
  ShowWindow(subject,SW_RESTORE);Pump();
  Require(mode.Enter(),"mini reenter after restored maximize");
  Require(mode.Restore(true),"explicit second restore");
  // Background enter must not mutate geometry or focus.
  Focus(dummy);before=GetForegroundWindow();normal=Placement(subject);
  Require(!mode.Enter(),"reject background enter");
  Require(GetForegroundWindow()==before&&RectSame(normal.rcNormalPosition,Placement(subject).rcNormalPosition),"rejected entry unchanged");
  mini=nullptr;mode.Shutdown();DestroyWindow(subject);subject=nullptr;DestroyWindow(dummy);dummy=nullptr;
  std::cout<<"MINI_NATIVE_REVIEW_PASS"<<std::endl;return 0;
 }catch(const std::exception&e){
  mini=nullptr;if(subject)DestroyWindow(subject);if(dummy)DestroyWindow(dummy);
  std::cerr<<"MINI_NATIVE_REVIEW_FAILED: "<<e.what()<<std::endl;return 1;
 }
}
