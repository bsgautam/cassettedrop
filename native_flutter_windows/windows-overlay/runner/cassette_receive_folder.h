// Isolated Windows native storage primitive. Caller must run CopyVerified on a
// worker and marshal results back to Flutter's platform thread. No peer-supplied paths.
// Requires shell32, ole32, advapi32. Native physical tests required before release.
#pragma once
#include <windows.h>
#include <algorithm>
#include <cwchar>
#include <shobjidl.h>
#include <objbase.h>
#include <cstdint>
#include <cstddef>
#include <cstring>
#include <cwctype>
#include <functional>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

namespace cassette_folder {
constexpr std::uint64_t kLimit=2ULL*1024*1024*1024;
constexpr std::uint64_t kMargin=64ULL*1024*1024;
constexpr wchar_t kKey[]=L"Software\\CassetteDrop";
constexpr wchar_t kValue[]=L"ReceiveFolderV1";

inline void Require(bool v){if(!v)throw std::runtime_error("Selected local folder unavailable or storage operation failed.");}
// Fixed operation labels and immediate numeric Win32 errors: no paths or peer data.
inline void RequireWin(bool ok,const char* operation){if(!ok){const auto error=GetLastError();throw std::runtime_error(std::string(operation)+" (Win32 "+std::to_string(error)+")");}}
struct Handle {
 HANDLE h=INVALID_HANDLE_VALUE;
 explicit Handle(HANDLE v):h(v){}
 Handle(const Handle&)=delete;
 Handle& operator=(const Handle&)=delete;
 Handle(Handle&& o) noexcept:h(o.h){o.h=INVALID_HANDLE_VALUE;}
 ~Handle(){if(h!=INVALID_HANDLE_VALUE)CloseHandle(h);}
 explicit operator bool()const{return h!=INVALID_HANDLE_VALUE;}
};
template<class T>struct Com {
 T* p=nullptr;~Com(){if(p)p->Release();}
 Com(const Com&)=delete;Com& operator=(const Com&)=delete;Com()=default;
};
inline bool Equal(const std::wstring&a,const std::wstring&b){
 return CompareStringOrdinal(a.c_str(),static_cast<int>(a.size()),b.c_str(),static_cast<int>(b.size()),TRUE)==CSTR_EQUAL;
}
inline std::wstring Final(HANDLE h,DWORD volume=VOLUME_NAME_DOS){
 DWORD n=GetFinalPathNameByHandleW(h,nullptr,0,FILE_NAME_NORMALIZED|volume);Require(n>0&&n<32768);
 std::vector<wchar_t> b(n+1); DWORD k=GetFinalPathNameByHandleW(h,b.data(),static_cast<DWORD>(b.size()),FILE_NAME_NORMALIZED|volume);
 Require(k>0&&k<b.size());return std::wstring(b.data(),k);
}
inline std::wstring Dos(HANDLE h){
 auto p=Final(h);Require(p.size()>6&&p.rfind(L"\\\\?\\",0)==0&&std::iswalpha(p[4])&&p[5]==L':'&&p[6]==L'\\');
 return p.substr(4);
}
inline std::wstring Join(const std::wstring&a,const std::wstring&b){return a.back()==L'\\'?a+b:a+L"\\"+b;}
inline std::wstring Parent(const std::wstring&p){auto i=p.find_last_of(L'\\');Require(i!=std::wstring::npos&&i>2);return p.substr(0,i);}
inline std::wstring Leaf(const std::wstring&p){auto i=p.find_last_of(L'\\');Require(i!=std::wstring::npos);return p.substr(i+1);}
inline BY_HANDLE_FILE_INFORMATION Info(HANDLE h){
 BY_HANDLE_FILE_INFORMATION i{};Require(GetFileInformationByHandle(h,&i)!=FALSE);return i;
}
inline std::wstring Id(HANDLE h) {
 auto i=Info(h);
 return std::to_wstring(i.dwVolumeSerialNumber)+L":"+std::to_wstring(i.nFileIndexHigh)+L":"+std::to_wstring(i.nFileIndexLow);
}
inline std::uint64_t Bytes(HANDLE h){LARGE_INTEGER n{};Require(GetFileSizeEx(h,&n)!=FALSE&&n.QuadPart>=0);return static_cast<std::uint64_t>(n.QuadPart);}
inline std::wstring Guid(){
 GUID guid{};Require(SUCCEEDED(CoCreateGuid(&guid)));wchar_t b[40]{};Require(StringFromGUID2(guid,b,40)>0);
 std::wstring s(b),out;for(wchar_t c:s)if(std::iswxdigit(c))out.push_back(c);Require(out.size()==32);return out;
}
inline std::wstring SafeName(const std::wstring&name){
 std::wstring clean;for(wchar_t c:name){
  if(clean.size()>=100)break;
  // Preserve normal Unicode from the user filename, except invalid Win32 characters.
  clean.push_back((c>=0x20&&c!=0x7f&&wcschr(L"\\/:*?\"<>|",c)==nullptr)?c:L'_');
 }
 if(!clean.empty()&&clean.back()>=0xd800&&clean.back()<=0xdbff)clean.pop_back();
 while(!clean.empty()&&(clean.back()==L'.'||clean.back()==L' '))clean.pop_back();
 while(!clean.empty()&&(clean.front()==L'.'||clean.front()==L' '))clean.erase(clean.begin());
 if(clean.empty())clean=L"received-file";
 auto dot=clean.find_last_of(L'.');std::wstring ext;
 if(dot!=std::wstring::npos&&dot>0&&clean.size()-dot<=13){ext=clean.substr(dot);clean.resize(dot);}
 // Random prefix avoids Windows reserved basenames (CON/AUX/etc) and collisions.
 return Guid()+L"-"+clean+ext;
}
inline bool ReparseFreePath(const std::wstring&path){
 if(path.size()<3||path[1]!=L':'||path[2]!=L'\\'||!std::iswalpha(path[0]))return false;
 if(path.find(L'/',0)!=std::wstring::npos||path.find(L':',2)!=std::wstring::npos||path.find(L'\n')!=std::wstring::npos)return false;
 std::wstring part=path.substr(0,3);
 auto rootattr=GetFileAttributesW(part.c_str());
 if(rootattr==INVALID_FILE_ATTRIBUTES||(rootattr&FILE_ATTRIBUTE_REPARSE_POINT))return false;
 for(size_t i=3;i<path.size();){
  const auto j=path.find(L'\\',i);auto item=path.substr(i,j==std::wstring::npos?std::wstring::npos:j-i);
  if(item.empty()||item==L"."||item==L"..")return false;
  part=Join(part,item);
  auto a=GetFileAttributesW(part.c_str());
  if(a==INVALID_FILE_ATTRIBUTES||(a&FILE_ATTRIBUTE_REPARSE_POINT))return false;
  if(j==std::wstring::npos)break;i=j+1;
 }
 return true;
}
inline Handle OpenDir(const std::wstring&path){
 Require(path.size()>3&&ReparseFreePath(path));
 wchar_t root[32768]{};Require(GetVolumePathNameW(path.c_str(),root,32768)!=FALSE);
 const auto type=GetDriveTypeW(root);Require(type==DRIVE_FIXED||type==DRIVE_REMOVABLE);
 // Pin the destination directory against rename/delete during copy.
 Handle h(CreateFileW(path.c_str(),FILE_READ_ATTRIBUTES|FILE_LIST_DIRECTORY|FILE_ADD_FILE|FILE_TRAVERSE,
   FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,
   FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
 Require(static_cast<bool>(h));
 auto i=Info(h.h);Require((i.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0&&
                         (i.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT)==0);
 Require(Equal(Dos(h.h),path));return h;
}
struct Selection{std::wstring path,id,generation;};
struct Capacity{std::uint64_t free_bytes;std::uint64_t max_file_bytes;bool max_known;std::wstring volume_id,filesystem;};
inline Capacity ProbeHandle(HANDLE h) {
 auto path=Dos(h);
 wchar_t root[32768]{},fs[64]{};
 Require(GetVolumePathNameW(path.c_str(),root,32768)!=FALSE);
 ULARGE_INTEGER free{};Require(GetDiskFreeSpaceExW(path.c_str(),&free,nullptr,nullptr)!=FALSE);
 DWORD vol_flags=0;Require(GetVolumeInformationW(root,nullptr,0,nullptr,nullptr,&vol_flags,fs,64)!=FALSE&&
   !(vol_flags&FILE_READ_ONLY_VOLUME));
 const std::wstring filesystem(fs);
 const auto f=Final(h,VOLUME_NAME_GUID);
 auto end=f.find(L'}');Require(end!=std::wstring::npos);
 bool fat=Equal(filesystem,L"FAT32"),known=fat||Equal(filesystem,L"NTFS")||Equal(filesystem,L"exFAT")||Equal(filesystem,L"ReFS");
 return {free.QuadPart,fat?0xffffffffULL:static_cast<std::uint64_t>((std::numeric_limits<std::int64_t>::max)()),known,f.substr(0,end+1),filesystem};
}
inline const wchar_t* RegistryPath(){return kKey;}
inline bool ReadSelection(Selection& result){
 DWORD n=0,type=0;
 auto rc=RegGetValueW(HKEY_CURRENT_USER,RegistryPath(),kValue,RRF_RT_REG_SZ,&type,nullptr,&n);
 if(rc==ERROR_FILE_NOT_FOUND||rc==ERROR_PATH_NOT_FOUND)return false;
 Require(rc==ERROR_SUCCESS&&n>=sizeof(wchar_t)&&n<65536);
 std::vector<wchar_t>b(n/sizeof(wchar_t)+1,0);
 Require(RegGetValueW(HKEY_CURRENT_USER,RegistryPath(),kValue,RRF_RT_REG_SZ,&type,b.data(),&n)==ERROR_SUCCESS);
 std::wstring all(b.data());auto a=all.find(L'\n'),c=all.find(L'\n',a==std::wstring::npos?a:a+1);
 Require(a!=std::wstring::npos&&c!=std::wstring::npos&&all.find(L'\n',c+1)==std::wstring::npos);
 result={all.substr(0,a),all.substr(a+1,c-a-1),all.substr(c+1)};
 Require(!result.id.empty()&&result.generation.size()==32);return true;
}
inline void Persist(const Selection& s){
 HKEY h=nullptr;Require(RegCreateKeyExW(HKEY_CURRENT_USER,RegistryPath(),0,nullptr,0,KEY_SET_VALUE,nullptr,&h,nullptr)==ERROR_SUCCESS);
 auto v=s.path+L"\n"+s.id+L"\n"+s.generation;
 auto rc=RegSetValueExW(h,kValue,0,REG_SZ,reinterpret_cast<const BYTE*>(v.c_str()),static_cast<DWORD>((v.size()+1)*sizeof(wchar_t)));
 RegCloseKey(h);Require(rc==ERROR_SUCCESS);
}
inline void Reset(){
 auto r=RegDeleteKeyValueW(HKEY_CURRENT_USER,RegistryPath(),kValue);
 Require(r==ERROR_SUCCESS||r==ERROR_FILE_NOT_FOUND||r==ERROR_PATH_NOT_FOUND);
}
inline Handle Validate(const Selection& s){
 auto h=OpenDir(s.path);Require(Id(h.h)==s.id);return h;
}
// Caller must serialize choose/reset against an active worker copy.
inline bool Choose(HWND owner,Selection& result) {
 Com<IFileOpenDialog> dialog;
 Require(SUCCEEDED(CoCreateInstance(CLSID_FileOpenDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&dialog.p))));
 DWORD options=0;Require(SUCCEEDED(dialog.p->GetOptions(&options)));
 Require(SUCCEEDED(dialog.p->SetOptions(options|FOS_PICKFOLDERS|FOS_FORCEFILESYSTEM|FOS_PATHMUSTEXIST|FOS_NOCHANGEDIR)));
 auto hr=dialog.p->Show(owner);if(hr==HRESULT_FROM_WIN32(ERROR_CANCELLED))return false;Require(SUCCEEDED(hr));
 Com<IShellItem> selected;Require(SUCCEEDED(dialog.p->GetResult(&selected.p)));
 PWSTR raw=nullptr;Require(SUCCEEDED(selected.p->GetDisplayName(SIGDN_FILESYSPATH,&raw))&&raw);
 std::wstring path(raw);CoTaskMemFree(raw);
 auto h=OpenDir(path);
 auto canonical=Dos(h.h);auto cap=ProbeHandle(h.h);Require(cap.max_known);
 // Directory permissions can still change between selection and use.
 result={canonical,Id(h.h),Guid()};Persist(result);return true;
}
inline Capacity Probe(const Selection&s){auto h=Validate(s);return ProbeHandle(h.h);}
inline std::wstring TempBase(){
 wchar_t buffer[32768]{};DWORD n=GetTempPathW(32768,buffer);Require(n>0&&n<32768);
 std::wstring p(buffer,n);while(p.size()>3&&p.back()==L'\\')p.pop_back();return p;
}
inline Capacity ProbeTemp(){auto h=OpenDir(TempBase());return ProbeHandle(h.h);}
inline void MarkDelete(HANDLE h){
 FILE_DISPOSITION_INFO d{};d.DeleteFile=TRUE;Require(SetFileInformationByHandle(h,FileDispositionInfo,&d,sizeof(d))!=FALSE);
}
struct Pending {
 HANDLE h;bool committed=false;
 ~Pending(){if(!committed){FILE_DISPOSITION_INFO d{};d.DeleteFile=TRUE;SetFileInformationByHandle(h,FileDispositionInfo,&d,sizeof(d));}}
};
inline void CheckCanceled(const std::function<bool()>& canceled){Require(!canceled());}
inline std::wstring CopyVerified(const Selection&s,const std::wstring&source,const std::wstring&name,
   std::uint64_t expected,const std::function<bool()>& canceled,const std::function<bool()>& begin_commit){
 Require(expected<=kLimit);CheckCanceled(canceled);
 auto dest=Validate(s);auto cap=ProbeHandle(dest.h);Require(cap.max_known&&expected<=cap.max_file_bytes&&cap.free_bytes>=expected+kMargin);
 // Ensure the actual source is an immediate app-created cache folder's verified incoming.part.
 auto base=OpenDir(TempBase());Require(ReparseFreePath(source));
 Handle input(CreateFileW(source.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,
                          FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_SEQUENTIAL_SCAN,nullptr));
 RequireWin(static_cast<bool>(input),"Open verified source");auto ii=Info(input.h);
 Require(!(ii.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)));
 auto actual=Dos(input.h),dir=Parent(actual);
 Require(Equal(Leaf(actual),L"incoming.part")&&Leaf(dir).rfind(L"cassettedrop-",0)==0&&Equal(Parent(dir),Dos(base.h))&&
   Bytes(input.h)==expected);
 auto leaf=SafeName(name),part=Guid()+L".cassettedrop.part";
 auto part_path=Join(Dos(dest.h),part);
 Handle output(CreateFileW(part_path.c_str(),GENERIC_READ|GENERIC_WRITE|DELETE,0,nullptr,CREATE_NEW,
   FILE_FLAG_OPEN_REPARSE_POINT|FILE_FLAG_SEQUENTIAL_SCAN,nullptr));
 RequireWin(static_cast<bool>(output),"Create exclusive destination part");Pending cleanup{output.h};
 // CREATE_NEW never replaces an existing file, and verify actual parent before first write.
 auto oi=Info(output.h);Require(!(oi.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))&&
   Equal(Parent(Dos(output.h)),Dos(dest.h))&&Equal(Leaf(Dos(output.h)),part));
 std::vector<unsigned char> a(128*1024),b(128*1024);std::uint64_t copied=0;
 while(copied<expected){
  CheckCanceled(canceled);DWORD got=0,written=0;
  const auto want=static_cast<DWORD>((std::min)(static_cast<std::uint64_t>(a.size()),expected-copied));
  RequireWin(ReadFile(input.h,a.data(),want,&got,nullptr)!=FALSE,"Read verified source");Require(got>0);
  RequireWin(WriteFile(output.h,a.data(),got,&written,nullptr)!=FALSE,"Write destination part");Require(written==got);copied+=got;
 }
 Require(Bytes(input.h)==expected&&Bytes(output.h)==expected);RequireWin(FlushFileBuffers(output.h)!=FALSE,"Flush verified destination part");
 LARGE_INTEGER zero{};RequireWin(SetFilePointerEx(input.h,zero,nullptr,FILE_BEGIN)!=FALSE,"Rewind source");RequireWin(SetFilePointerEx(output.h,zero,nullptr,FILE_BEGIN)!=FALSE,"Rewind destination part");
 copied=0;
 while(copied<expected){
  CheckCanceled(canceled);DWORD got=0,checked=0;
  auto want=static_cast<DWORD>((std::min)(static_cast<std::uint64_t>(a.size()),expected-copied));
  RequireWin(ReadFile(input.h,a.data(),want,&got,nullptr)!=FALSE,"Read source for verification");Require(got>0);
  RequireWin(ReadFile(output.h,b.data(),got,&checked,nullptr)!=FALSE,"Read destination part for verification");Require(checked==got&&std::memcmp(a.data(),b.data(),got)==0);copied+=got;
 }
 CheckCanceled(canceled);auto latest=Validate(s);
 const auto pinned=Dos(dest.h),verified=Dos(latest.h);
 Require(Id(latest.h)==Id(dest.h)&&Equal(verified,pinned)&&ReparseFreePath(pinned));
 Require(Equal(Parent(Dos(output.h)),pinned)&&Equal(Leaf(Dos(output.h)),part));
 // Win32 FileRenameInfo supports an absolute filename with RootDirectory NULL.
 // Some systems reject non-null root/relative rename (ERROR_INVALID_PARAMETER).
 // Both checked destination handles deny delete-sharing and remain pinned;
 // target is constructed only from their exact verified canonical local path
 // and generated sanitized leaf. The opened source is the same verified part.
 // No replacement, no path traversal, and final verification stays mandatory.
 const auto absolute=Join(verified,leaf);
 Require(Equal(Parent(absolute),pinned)&&Equal(Leaf(absolute),leaf));
 const auto sz=offsetof(FILE_RENAME_INFO,FileName)+(absolute.size()+1)*sizeof(wchar_t);
 Require(sz<=65536);
 std::vector<unsigned char> rename(sz,0);auto info=reinterpret_cast<FILE_RENAME_INFO*>(rename.data());
 info->ReplaceIfExists=FALSE;info->RootDirectory=nullptr;
 info->FileNameLength=static_cast<DWORD>(absolute.size()*sizeof(wchar_t));
 std::memcpy(info->FileName,absolute.data(),info->FileNameLength);
 // Begin commit is atomic with cancellation in the caller's transfer state.
 Require(begin_commit());
 RequireWin(SetFileInformationByHandle(output.h,FileRenameInfo,info,static_cast<DWORD>(rename.size()))!=FALSE,"Commit verified file without replacement");
 auto final=Dos(output.h);Require(Equal(Parent(final),Dos(dest.h))&&Equal(Leaf(final),leaf)&&Bytes(output.h)==expected);
 cleanup.committed=true;return final;
}
} // namespace cassette_folder
