// Review-only native primitive tests; no registry/picker mutation or peer sockets.
// CI creates a fresh TEMP/TMP directory for this child; no writes outside it.
#include "../windows-overlay/runner/cassette_receive_folder.h"
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
namespace fs=std::filesystem;
using namespace cassette_folder;
namespace {
void Check(bool yes,const char* name) {
 if(!yes)throw std::runtime_error(name);
 std::cout<<"PASS "<<name<<std::endl;
}
template<class F>void Reject(F f,const char* name){
 bool failed=false;try{f();}catch(const std::exception&){failed=true;}
 Check(failed,name);
}
std::vector<unsigned char> Read(const std::wstring& path) {
 std::ifstream input(fs::path(path),std::ios::binary);
 if(!input)throw std::runtime_error("Cannot read test fixture");
 return {std::istreambuf_iterator<char>(input),std::istreambuf_iterator<char>()};
}
size_t Count(const std::wstring& path){
 size_t n=0;for(const auto& item:fs::directory_iterator(path)){
  Check(item.is_regular_file(),"destination contains only regular files");
  Check(item.path().extension()!=L".part","no orphan partially copied file");
  ++n;
 }
 return n;
}
}
int main(){
 std::wstring scratch,dest;
 try {
  wchar_t gate[16]{};
  Check(GetEnvironmentVariableW(L"GITHUB_ACTIONS",gate,16)>0&&std::wstring(gate)==L"true","disposable hosted CI only");
  const auto base=TempBase();
  wchar_t explicit_base[32768]{};
  auto n=GetEnvironmentVariableW(L"CASSETTEDROP_REVIEW_TEMP",explicit_base,32768);
  Check(n>0&&n<32768&&Equal(base,std::wstring(explicit_base,n)),"exact isolated child temporary directory");
  Check(ReparseFreePath(base),"runner fixture root not reparse");
  scratch=Join(base,L"cassettedrop-"+Guid());
  dest=Join(base,L"destination-"+Guid());
  Check(CreateDirectoryW(scratch.c_str(),nullptr)&&CreateDirectoryW(dest.c_str(),nullptr),"fresh fixture directories");
  const auto source=Join(scratch,L"incoming.part");
  std::vector<unsigned char> bytes(3*128*1024+17);
  for(size_t i=0;i<bytes.size();++i)bytes[i]=static_cast<unsigned char>((i*37+19)%251);
  {
   Handle file(CreateFileW(source.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr));
   DWORD wrote=0;Check(static_cast<bool>(file)&&WriteFile(file.h,bytes.data(),static_cast<DWORD>(bytes.size()),&wrote,nullptr)&&wrote==bytes.size(),"write exact synthetic source");
  }
  Selection sel;
  {auto directory=OpenDir(dest);sel={Dos(directory.h),Id(directory.h),Guid()};}
  auto capacity=Probe(sel),temp=ProbeTemp();
  Check(capacity.max_known&&capacity.free_bytes>=bytes.size()+kMargin&&temp.max_known&&capacity.volume_id==temp.volume_id,"actual destination and temporary same-volume capacity");
  auto pass=[](){return true;};auto no=[](){return false;};
  const auto first=CopyVerified(sel,source,L"CON.txt",bytes.size(),no,pass);
  Check(Equal(Parent(first),dest)&&Read(first)==bytes,"verified actual bytes and safe reserved basename");
  const auto second=CopyVerified(sel,source,L"CON.txt",bytes.size(),no,pass);
  Check(first!=second&&Read(first)==bytes&&Read(second)==bytes,"collision-safe repeated copy does not overwrite");
  Check(Count(dest)==2,"exact two completed outputs");
  const auto third=CopyVerified(sel,source,L"..\\bad/evil:filename.txt",bytes.size(),no,pass);
  Check(Equal(Parent(third),dest)&&Read(third)==bytes,"unsafe filename sanitized without path escape");
  Check(Count(dest)==3,"no extra unexpected file");
  auto old=sel;old.id=L"not the selected directory";
  Reject([&](){CopyVerified(old,source,L"x",bytes.size(),no,pass);},"invalid selection identity rejected");
  Reject([&](){CopyVerified(sel,source,L"x",kLimit+1,no,pass);},"size cap rejected before copy");
  Reject([&](){CopyVerified(sel,source,L"x",bytes.size()+1,no,pass);},"source size mismatch rejected");
  Reject([&](){CopyVerified(sel,third,L"x",bytes.size(),no,pass);},"non-scratch source rejected");
  int checks=0;
  Reject([&](){CopyVerified(sel,source,L"cancel",bytes.size(),[&](){return ++checks>=3;},pass);},"mid-copy cancellation rejected");
  Check(checks>=3&&Count(dest)==3,"mid-copy cancellation cleaned temporary output");
  Reject([&](){CopyVerified(sel,source,L"precommit",bytes.size(),no,no);},"commit refusal rejected");
  Check(Count(dest)==3&&Read(source)==bytes,"commit refusal cleaned output and retained source");
  Check(Read(first)==bytes&&Read(second)==bytes&&Read(third)==bytes,"previous results unchanged");
  // Exactly these fresh fixture-owned paths; no symlink traversal.
  fs::remove(first);fs::remove(second);fs::remove(third);fs::remove(source);
  Check(fs::remove(dest)&&fs::remove(scratch),"removed exact isolated fixture files and empty directories");
  std::cout<<"FOLDER_NATIVE_REVIEW_PASS"<<std::endl;return 0;
 }catch(const std::exception& e){
  // Leave failed fixtures in the disposable runner sandbox for diagnostic
  // cleanup by its lifecycle, never traverse an unexpected path.
  std::cerr<<"FOLDER_NATIVE_REVIEW_FAILED: "<<e.what()<<" (Win32 "<<GetLastError()<<")"<<std::endl;return 1;
 }
}
