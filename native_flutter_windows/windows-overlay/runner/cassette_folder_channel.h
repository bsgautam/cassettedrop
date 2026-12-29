// Isolated future-only Flutter Windows channel integration for cassette_receive_folder.h.
// Register on Flutter platform thread; worker never calls Flutter. MessageHandler
// drains result on UI thread, Close joins before Flutter engine destruction.
// Native compilation and physical QA still required.
#pragma once
#include "cassette_receive_folder.h"
#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <thread>
#include <utility>

namespace cassette_folder {
using Value=flutter::EncodableValue;
using Map=flutter::EncodableMap;
using Result=flutter::MethodResult<Value>;
using Call=flutter::MethodCall<Value>;
constexpr UINT kFolderCompleteMessage=WM_APP+0x341;
constexpr UINT_PTR kFolderTimer=0xCA55;

inline std::wstring Wide(const std::string&s) {
 Require(s.size()<=65536);
 if(s.empty())return {};
 const int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),nullptr,0);Require(n>0&&n<32768);
 std::wstring w(n,L'\0');Require(MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,s.data(),static_cast<int>(s.size()),w.data(),n)==n);
 Require(w.find(L'\0')==std::wstring::npos);return w;
}
inline std::string Utf8(const std::wstring&w) {
 if(w.empty())return {};
 const int n=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,w.data(),static_cast<int>(w.size()),nullptr,0,nullptr,nullptr);Require(n>0);
 std::string v(n,'\0');Require(WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,w.data(),static_cast<int>(w.size()),v.data(),n,nullptr,nullptr)==n);return v;
}
inline void Put(Map&m,const char*k,Value v){m[Value(k)]=std::move(v);}
inline Value Text(const std::wstring&w){return Value(Utf8(w));}
inline Value ByteValue(std::uint64_t n){Require(n<=static_cast<std::uint64_t>((std::numeric_limits<std::int64_t>::max)()));return Value(static_cast<std::int64_t>(n));}
inline const Value* Arg(const Call&call,const char*k){
 const auto* m=std::get_if<Map>(call.arguments());if(!m)return nullptr;
 auto it=m->find(Value(k));return it==m->end()?nullptr:&it->second;
}
inline std::string StringArg(const Call&call,const char*k){
 const auto* v=Arg(call,k);Require(v!=nullptr);const auto* s=std::get_if<std::string>(v);Require(s!=nullptr);return *s;
}
inline std::uint64_t SizeArg(const Call&call){
 const auto* v=Arg(call,"size");Require(v!=nullptr);
 if(const auto* n=std::get_if<std::int64_t>(v)){Require(*n>=0);return static_cast<std::uint64_t>(*n);}
 if(const auto* n=std::get_if<std::int32_t>(v)){Require(*n>=0);return static_cast<std::uint64_t>(*n);}
 throw std::runtime_error("Invalid size.");
}
inline bool TransferId(const std::string&s){
 if(s.size()<8||s.size()>128)return false;
 for(char c:s)if(!((c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9')||c=='_'||c=='-'))return false;
 return true;
}
class ReceiveFolderChannel : public std::enable_shared_from_this<ReceiveFolderChannel> {
 public:
 static std::shared_ptr<ReceiveFolderChannel> Create(flutter::BinaryMessenger* messenger,HWND owner) {
  auto self=std::shared_ptr<ReceiveFolderChannel>(new ReceiveFolderChannel(messenger,owner));
  std::weak_ptr<ReceiveFolderChannel> weak=self;
  self->channel_->SetMethodCallHandler([weak](const Call&call,std::unique_ptr<Result> result){
    if(auto p=weak.lock())p->HandleCall(call,std::move(result));
    else result->Error("CLOSED","Folder interface closed.");
  });
  return self;
 }
 ~ReceiveFolderChannel(){Close();}
 ReceiveFolderChannel(const ReceiveFolderChannel&)=delete;
 ReceiveFolderChannel& operator=(const ReceiveFolderChannel&)=delete;
 // Only FlutterWindow platform/UI thread invokes this.
 bool HandleMessage(UINT msg,WPARAM wparam) noexcept {
  if(msg!=kFolderCompleteMessage && !(msg==WM_TIMER&&wparam==kFolderTimer))return false;
  try{Finish();}catch(...){/* Don't throw through Win32 WndProc. */}
  return true;
 }
 // Must be called in OnDestroy before the controller/engine is destroyed.
 void Close() noexcept {
  if(closed_)return;closed_=true;
  if(channel_)channel_->SetMethodCallHandler(nullptr);
  KillTimer(owner_,kFolderTimer);
  CancelIo();
  if(worker_.joinable())worker_.join();
  pending_.reset(); // Engine is about to be destroyed; no callback after this.
  channel_.reset();
 }
 private:
 struct Outcome{bool success=false;Map data;};
 explicit ReceiveFolderChannel(flutter::BinaryMessenger* messenger,HWND owner)
 :owner_(owner),channel_(std::make_unique<flutter::MethodChannel<Value>>(messenger,
   "in.cassettedrop/native_files",&flutter::StandardMethodCodec::GetInstance())){}
 HWND owner_;
 bool closed_=false,picking_=false;
 std::unique_ptr<flutter::MethodChannel<Value>> channel_;
 std::unique_ptr<Result> pending_;
 std::string transfer_id_;
 std::atomic<int> state_{0}; // 0 copying, 1 canceled, 2 committing
 std::thread worker_;
 std::mutex outcome_mutex_;
 std::optional<Outcome> outcome_;
 void CancelIo() noexcept {
  int expected=0;
  if(worker_.joinable()&&state_.compare_exchange_strong(expected,1))
    CancelSynchronousIo(worker_.native_handle());
 }
 Map Describe(){
  Map out;Selection s;
  try{
   if(!ReadSelection(s)){
    Put(out,"selected",Value(false));Put(out,"valid",Value(true));Put(out,"location",Value("Default receive folder"));
    return out;
   }
   auto d=Probe(s),temp=ProbeTemp();
   Put(out,"selected",Value(true));Put(out,"valid",Value(true));Put(out,"generation",Text(s.generation));
   Put(out,"location",Text(s.path));Put(out,"localProvider",Value(true));
   Put(out,"destinationFreeBytes",ByteValue(d.free_bytes));Put(out,"destinationVolumeId",Text(d.volume_id));
   Put(out,"destinationMaxFileBytes",d.max_known?ByteValue(d.max_file_bytes):Value());
   Put(out,"temporaryFreeBytes",ByteValue(temp.free_bytes));Put(out,"temporaryVolumeId",Text(temp.volume_id));
   Put(out,"temporaryMaxFileBytes",temp.max_known?ByteValue(temp.max_file_bytes):Value());
   Put(out,"capacityKnown",Value(d.max_known&&temp.max_known));
  }catch(...){
   // A corrupt/revoked stored selection is not the same as a reset; fail closed.
   out.clear();Put(out,"selected",Value(true));Put(out,"valid",Value(false));
   Put(out,"location",Value("Previously selected folder unavailable"));Put(out,"capacityKnown",Value(false));
  }
  return out;
 }
 void Finish(){
  if(!pending_)return;
  std::optional<Outcome> result;
  {std::lock_guard<std::mutex> lock(outcome_mutex_);if(!outcome_)return;result=std::move(outcome_);outcome_.reset();}
  if(worker_.joinable())worker_.join();
  KillTimer(owner_,kFolderTimer);
  auto reply=std::move(pending_);transfer_id_.clear();
  if(closed_)return;
  if(result->success)reply->Success(Value(result->data));
  else reply->Error("SAVE_FAILED","Selected folder save did not complete. No other folder was used. Check for a partial file if the volume was disconnected.");
 }
 void HandleCall(const Call&call,std::unique_ptr<Result> result){
  if(closed_){result->Error("CLOSED","Folder interface closed.");return;}
  try{
   const auto& method=call.method_name();
   if(method=="cancelReceiveFolderSave"){
    const auto id=StringArg(call,"id");
    const bool prior=pending_&&id==transfer_id_&&state_.load()==0;
    if(prior)CancelIo();
    result->Success(Value(prior&&state_.load()==1));return;
   }
   if(method=="getReceiveFolder"){
    // Reading registry and probing a local volume only; never enumerates user files.
    if(pending_||picking_){result->Error("BUSY","Finish the active folder operation.");return;}
    result->Success(Value(Describe()));return;
   }
   if(method=="chooseReceiveFolder"){
    if(pending_||picking_){result->Error("BUSY","Finish the active folder operation.");return;}
    picking_=true;Selection s;bool selected=false;
    try{selected=Choose(owner_,s);}catch(...){picking_=false;throw;}
    picking_=false;
    if(closed_)return; // modal dialog can dispatch a shutdown message
    if(!selected)result->Success();else result->Success(Value(Describe()));return;
   }
   if(method=="resetReceiveFolder"){
    if(pending_||picking_){result->Error("BUSY","Finish the active folder operation.");return;}
    Reset();result->Success(Value(Describe()));return;
   }
   if(method=="saveVerifiedFolder"){
    if(pending_||picking_||worker_.joinable()){result->Error("BUSY","Another folder operation is active.");return;}
    auto id=StringArg(call,"id");auto gen=Wide(StringArg(call,"generation"));
    auto path=Wide(StringArg(call,"path")),name=Wide(StringArg(call,"name"));auto bytes=SizeArg(call);
    Require(TransferId(id)&&gen.size()==32&&name.size()<=512&&bytes<=kLimit);
    Selection s;Require(ReadSelection(s)&&s.generation==gen);
    Require(SetTimer(owner_,kFolderTimer,250,nullptr)!=0);
    transfer_id_=id;state_.store(0);pending_=std::move(result);
    try{
     worker_=std::thread([this,s,path,name,bytes](){
       Outcome out;
       try{
        const auto saved=CopyVerified(s,path,name,bytes,
            [this](){return state_.load()==1;},
            [this](){int expected=0;return state_.compare_exchange_strong(expected,2);});
        Put(out.data,"path",Text(saved));Put(out.data,"name",Text(Leaf(saved)));
        Put(out.data,"location",Text(s.path));Put(out.data,"size",ByteValue(bytes));out.success=true;
       }catch(...){out.success=false;out.data.clear();}
       {std::lock_guard<std::mutex> lock(outcome_mutex_);outcome_=std::move(out);}
       // No Dart/Flutter references are accessed here. hwnd stays owned by runner;
       // Close joins before window/controller disposal. A failed post is handled on teardown.
       PostMessageW(owner_,kFolderCompleteMessage,0,0);
     });
    }catch(...){
     KillTimer(owner_,kFolderTimer);
     auto reply=std::move(pending_);transfer_id_.clear();
     if(reply)reply->Error("SAVE_FAILED","Could not start folder save.");
    }
    return;
   }
   result->NotImplemented(); // Existing Windows notification fallbacks remain unchanged.
  }catch(...){
   if(result&&!closed_)result->Error("FOLDER_FAILED","Selected folder unavailable or storage operation failed.");
  }
 }
};
} // namespace cassette_folder
