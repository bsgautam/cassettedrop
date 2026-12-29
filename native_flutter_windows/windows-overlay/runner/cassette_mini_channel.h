// Flutter Windows platform-thread adapter for one owning HWND. Separate from
// native_files folder/notification channel. Future-only until native QA.
#pragma once
#include "cassette_mini_window.h"
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <memory>
#include <utility>

namespace cassette_mini {
using Value=flutter::EncodableValue;
using Map=flutter::EncodableMap;
using Result=flutter::MethodResult<Value>;
using Call=flutter::MethodCall<Value>;
constexpr UINT_PTR kEnterFrameTimer=0xCA56;
class MiniWindowChannel : public std::enable_shared_from_this<MiniWindowChannel> {
 public:
 static std::shared_ptr<MiniWindowChannel> Create(flutter::BinaryMessenger* messenger,HWND owner){
  auto self=std::shared_ptr<MiniWindowChannel>(new MiniWindowChannel(messenger,owner));
  std::weak_ptr<MiniWindowChannel> weak=self;
  self->channel_->SetMethodCallHandler([weak](const Call& call,std::unique_ptr<Result> result){
    if(auto p=weak.lock())p->CallMethod(call,std::move(result));
    else result->Success(Value(false));
  });
  return self;
 }
 ~MiniWindowChannel(){Close();}
 MiniWindowChannel(const MiniWindowChannel&)=delete;
 MiniWindowChannel& operator=(const MiniWindowChannel&)=delete;
 // Early intercept prevents normal min sizing/WM_CLOSE from overriding mini.
 bool PreMessage(UINT message,WPARAM wp,LPARAM lp) noexcept {
  if(closed_)return false;
  try{
   if(message==WM_ENDSESSION&&wp){shutting_down_=true;KillTimer(owner_,kEnterFrameTimer);enter_result_.reset();return false;}
   if(message==WM_TIMER&&wp==kEnterFrameTimer){
    if(enter_result_){if(!trace_tick_){trace_tick_=true;Trace("review_tick_started");}const auto state=mini_.AdvanceEnter();if(state!=EnterResult::pending){Trace(state==EnterResult::settled?"review_tick_settled":"review_tick_failed");CompleteEnter(state==EnterResult::settled);}else if(!trace_pending_){trace_pending_=true;Trace("review_tick_pending");}}
    else KillTimer(owner_,kEnterFrameTimer);
    return true;
   }
   if(message==WM_GETMINMAXINFO)return mini_.MinMax(lp);
   const bool restore_command=message==WM_CLOSE||
       (message==WM_KEYDOWN&&wp==VK_ESCAPE&&Foreground(owner_))||
       (message==WM_SYSCOMMAND&&(wp&0xfff0)==SC_MAXIMIZE);
   if(!shutting_down_&&mini_.needs_restore()&&restore_command){
    if(enter_result_){const bool restored=mini_.CancelEnter();CompleteEnter(false);Event(restored?"restored":"recoveryRequired");return true;}
    if(mini_.Restore(true))Event("restored");
    else Event("recoveryRequired");
    return true; // Keep existing transfer and window alive; next Close normal.
   }
   if(mini_.active()&&message==WM_SYSCOMMAND&&(wp&0xfff0)==SC_SIZE)return true;
  }catch(...){return false;}
  return false;
 }
 // Flutter must still receive DPI and activation/window-size messages. The
 // caller invokes this AFTER HandleTopLevelWindowProc, before Win32Window base,
 // irrespective of its optional result. Only mini WM_DPICHANGED is consumed.
 bool PostFlutterMessage(UINT message,WPARAM wp,LPARAM lp) noexcept {
  if(closed_)return false;
  try{
   // The timer validates actual DPI/work area every frame. Do not restore
   // reentrantly inside SetWindowPos's synchronous nested messages.
   if(enter_result_&&(message==WM_DPICHANGED||message==WM_DISPLAYCHANGE||message==WM_SETTINGCHANGE)){
    return message==WM_DPICHANGED;
   }
   if(message==WM_DPICHANGED&&mini_.active()){
    const bool was=mini_.active();
    const bool consumed=mini_.DpiChanged(wp,lp);
    if(was&&!mini_.active())Event("restored");
    return consumed;
   }
   if(message==WM_DISPLAYCHANGE||message==WM_SETTINGCHANGE){
    if(mini_.EnvironmentChanged(true))Event("restored");
   }else if(message==WM_WINDOWPOSCHANGED||(message==WM_SIZE&&wp==SIZE_RESTORED)){
    if(mini_.EnvironmentChanged(false))Event("restored");
   }else if(message==WM_ACTIVATE){
    // Deferred original maximized state can be restored only when user has
    // actually brought the normal window forward; no new Dart state transition.
    mini_.Activated(wp);
   }
  }catch(...){return false;}
  return false;
 }
 void Close() noexcept {
  if(closed_)return;closed_=true;KillTimer(owner_,kEnterFrameTimer);enter_result_.reset();
  if(channel_)channel_->SetMethodCallHandler(nullptr);
  mini_.Shutdown();channel_.reset();
 }
 private:
 MiniWindowChannel(flutter::BinaryMessenger* messenger,HWND owner):owner_(owner),mini_(owner),
  channel_(std::make_unique<flutter::MethodChannel<Value>>(messenger,"in.cassettedrop/mini_window",
    &flutter::StandardMethodCodec::GetInstance())){}
 HWND owner_;
 MiniWindow mini_;
 std::unique_ptr<flutter::MethodChannel<Value>> channel_;
 std::unique_ptr<Result> enter_result_;
 void CompleteEnter(bool ok){
  KillTimer(owner_,kEnterFrameTimer);auto reply=std::move(enter_result_);
  Trace("review_reply_start");if(!closed_&&reply)reply->Success(Value(ok));Trace("review_reply_end");
  if(!ok&&mini_.needs_restore())Event("recoveryRequired");
 }
 bool closed_=false,shutting_down_=false;
 const bool trace_review_=GetEnvironmentVariableW(L"CASSETTEDROP_MINI_VISUAL_READY",nullptr,0)>0;
 bool trace_tick_=false,trace_pending_=false;
 void Trace(const char* stage){if(trace_review_)Event(stage);}
 void Event(const char* method){
  if(!closed_&&channel_)channel_->InvokeMethod(method,nullptr);
 }
 static bool Arg(const Call&call,const char* name,bool* output){
  const auto* map=std::get_if<Map>(call.arguments());if(!map)return false;
  auto item=map->find(Value(name));if(item==map->end())return false;
  const auto* v=std::get_if<bool>(&item->second);if(!v)return false;
  *output=*v;return true;
 }
 void CallMethod(const Call& call,std::unique_ptr<Result> result){
  bool ok=false;
  if(closed_){result->Success(Value(false));return;}
  try{
   const auto& method=call.method_name();
   if(method=="enter"){
    if(enter_result_){result->Success(Value(false));return;}
    bool reduce=false;Arg(call,"reduceMotion",&reduce);
    trace_tick_=false;trace_pending_=false;Trace("review_enter_started");
    const auto state=mini_.BeginEnter(!reduce&&SystemAllowsAnimation());
    if(state==EnterResult::pending){
     Trace("review_enter_pending");enter_result_=std::move(result);
     if(!SetTimer(owner_,kEnterFrameTimer,15,nullptr)){Trace("review_timer_failed");mini_.CancelEnter();CompleteEnter(false);}else Trace("review_timer_armed");
     return;
    }
    Trace("review_enter_immediate");ok=state==EnterResult::settled;
   }
   else if(method=="restore"){
    bool user=false;if(Arg(call,"userInitiated",&user)){
     if(enter_result_){ok=mini_.CancelEnter();CompleteEnter(false);}else ok=mini_.Restore(user);
    }
   }
   else if(method=="setPinned"){bool pin=false;ok=Arg(call,"pinned",&pin)&&mini_.Pin(pin);}
   else {result->NotImplemented();return;}
   if(!ok&&mini_.needs_restore()&&(method=="restore"||method=="enter"))Event("recoveryRequired");
  }catch(...){ok=false;}
  if(!closed_&&result)result->Success(Value(ok));
 }
};
} // namespace cassette_mini
