// Remembering is negotiated only over an already-authenticated DTLS channel.
// This state machine is transport-free; callers must not instantiate it for
// unverified, manual or stale sessions. Never log frames, contributions or roots.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as hashes;

const rememberedCapability='remember-v1';
String _b64(List<int> x)=>base64Url.encode(x).replaceAll('=','');
Uint8List? _bytes(String value){
  if(!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value))return null;
  try{final b=base64Url.decode(base64Url.normalize(value));return b.length==32&&_b64(b)==value?b:null;}catch(_){return null;}
}
Uint8List _random32()=>Uint8List.fromList(List.generate(32,(_)=>Random.secure().nextInt(256)));
Uint8List _hmac(List<int> key,List<int> data)=>Uint8List.fromList(hashes.Hmac(hashes.sha256,key).convert(data).bytes);
bool _same(List<int> a,List<int> b){if(a.length!=b.length)return false;var diff=0;for(var i=0;i<a.length;i++)diff|=a[i]^b[i];return diff==0;}
String rememberedRootId(List<int> root)=>_b64(_hmac(root,utf8.encode('CassetteDrop remembered record id v1')));
String encodeRememberRoot(List<int> root){if(root.length!=32)throw ArgumentError('Invalid remembered root');return _b64(root);}
Uint8List? decodeRememberRoot(String value)=>_bytes(value);

class RememberEnrollment {
  final String sid,proof,role;
  final bool localConsent;
  final Uint8List _local=_random32();
  Uint8List? _remote,_root;
  bool _intentSent=false,_remoteIntent=false,_localProof=false,_remoteProof=false;
  bool _localPrepared=false,_remotePrepared=false,_localCommitted=false,_remoteCommitted=false,_closed=false;
  RememberEnrollment({required this.sid,required this.proof,required this.role,required this.localConsent}){
    if(!RegExp(r'^[0-9a-f]{32}$').hasMatch(sid)||!RegExp(r'^[0-9a-f]{64}$').hasMatch(proof)||!['offer','answer'].contains(role))throw StateError('Invalid remembered enrollment context');
  }
  String get _other=>role=='offer'?'answer':'offer';
  bool get closed=>_closed;
  bool get canPrepare=>!_closed&&localConsent&&_remoteIntent&&_localProof&&_remoteProof&&_root!=null;
  bool get canCommit=>canPrepare&&_localPrepared&&_remotePrepared;
  bool get finished=>canCommit&&_localCommitted&&_remoteCommitted;
  bool get prepared=>_localPrepared;
  bool get committed=>_localCommitted;
  Map<String,dynamic> _frame(String stage,Map<String,dynamic> fields)=>{'t':rememberedCapability,'stage':stage,'sid':sid,'role':role,...fields};
  Map<String,dynamic> intent(){
    if(_closed||_intentSent)throw StateError('Remember intent already sent');
    _intentSent=true;return _frame('intent',{'remember':localConsent,if(localConsent)'contribution':_b64(_local)});
  }
  Uint8List _derive(){
    final remote=_remote!;
    final salt=hashes.sha256.convert(utf8.encode('CassetteDrop remembered root salt v1|$sid|$proof')).bytes;
    final ikm=Uint8List.fromList(role=='offer'?[..._local,...remote]:[...remote,..._local]);
    final extracted=_hmac(salt,ikm);ikm.fillRange(0,ikm.length,0);
    final key=_hmac(extracted,[...utf8.encode('CassetteDrop remembered root HKDF-SHA256 v1'),1]);
    extracted.fillRange(0,extracted.length,0);return key;
  }
  String _tag(String stage,String sender)=>_b64(_hmac(_root!,utf8.encode('CassetteDrop remembered $stage v1|$sender|$sid|$proof')));
  bool _tagValid(String stage,dynamic raw){
    if(raw is! String||_root==null)return false;
    final got=_bytes(raw),expected=_bytes(_tag(stage,_other));
    return got!=null&&expected!=null&&_same(got,expected);
  }
  // Returns a proof frame only after mutual positive intent and a valid contribution.
  // Duplicate or out-of-order fields fail closed; caller must abort provisional storage.
  Map<String,dynamic>? receive(Map<String,dynamic> frame){
    try{
      if(_closed||!_intentSent||frame['t']!=rememberedCapability||frame['sid']!=sid||frame['role']!=_other)throw StateError('Invalid remembered enrollment frame');
      final stage=frame['stage'];
      if(stage=='intent'){
        if(_remoteIntent||frame['remember'] is! bool||frame.length!=(frame['remember']==true?6:5))throw StateError('Invalid remembered intent');
        if(frame['remember']!=true||!localConsent){close();return null;}
        final remote=frame['contribution'];if(remote is! String||(_remote=_bytes(remote))==null)throw StateError('Invalid remembered contribution');
        if(_same(_local,_remote!))throw StateError('Remembered contributions must differ');
        _remoteIntent=true;_root=_derive();_localProof=true;return _frame('proof',{'tag':_tag('proof',role)});
      }
      if(frame.length!=5)throw StateError('Invalid remembered proof frame');
      if(stage=='proof'){
        if(!_remoteIntent||_remoteProof||!_tagValid('proof',frame['tag']))throw StateError('Invalid remembered proof');
        _remoteProof=true;return null;
      }
      if(stage=='prepared'){
        if(!canPrepare||_remotePrepared||!_tagValid('prepared',frame['tag']))throw StateError('Invalid remembered prepare proof');
        _remotePrepared=true;return null;
      }
      if(stage=='committed'){
        if(!canCommit||_remoteCommitted||!_tagValid('committed',frame['tag']))throw StateError('Invalid remembered commit proof');
        _remoteCommitted=true;return null;
      }
      throw StateError('Unknown remembered enrollment frame');
    }catch(_){close();throw StateError('Remembered enrollment did not authenticate');}
  }
  Uint8List copyRootForSecureStore(){if(!canPrepare)throw StateError('Remembered proof incomplete');return Uint8List.fromList(_root!);}
  Map<String,dynamic> markPrepared(){
    if(!canPrepare||_localPrepared)throw StateError('Remembered prepare state invalid');
    _localPrepared=true;return _frame('prepared',{'tag':_tag('prepared',role)});
  }
  Map<String,dynamic> markCommitted(){
    if(!canCommit||_localCommitted)throw StateError('Remembered commit state invalid');
    _localCommitted=true;return _frame('committed',{'tag':_tag('committed',role)});
  }
  void close(){if(_closed)return;_closed=true;_local.fillRange(0,_local.length,0);_remote?.fillRange(0,_remote!.length,0);_root?.fillRange(0,_root!.length,0);_remote=null;_root=null;}
}
