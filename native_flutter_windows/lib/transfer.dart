import 'dart:async';
import 'lan_pairing.dart';
import 'session_trust.dart';
import 'remember_enrollment.dart';
import 'remembered_vault.dart';
import 'remembered_reconnect.dart';
import 'pairing_arbitration.dart';
import 'connection_diagnostics.dart';
import 'receive_folder.dart';
import 'storage_capacity.dart';
import 'remembered_discovery.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
const origin='https://cassettedrop.vercel.app';
// File transfer only: never ask the native engine to create audio/video media sections.
const dataChannelOnlySdpConstraints=<String,dynamic>{'mandatory':<String,dynamic>{'OfferToReceiveAudio':false,'OfferToReceiveVideo':false},'optional':<dynamic>[]};
const chunkSize=65536, windowSize=1048576, maximumFileSize=2147483648;
final rng=Random.secure();
String hex(List<int> v)=>v.map((i)=>i.toRadixString(16).padLeft(2,'0')).join();
String randomId([int len=16])=>hex(List.generate(len,(_)=>rng.nextInt(256)));
String safeName(String raw){final s=raw.replaceAll(RegExp(r'[\\/<>:"|?*\x00-\x1f\x7f]'),'_').replaceAll(RegExp(r'^\.+|[. ]+$'),'');final b=StringBuffer();int length=0;for(final rune in s.runes.take(140)){final char=String.fromCharCode(rune),bytes=utf8.encode(char).length;if(length+bytes>180)break;b.write(char);length+=bytes;}final name=b.toString().replaceAll(RegExp(r'[. ]+$'),'');return name.isEmpty?'received-file':name;}
String sizeText(int n)=>n<1024?'$n B':n<1048576?(n/1024).toStringAsFixed(1)+' KB':n<1073741824?(n/1048576).toStringAsFixed(1)+' MB':(n/1073741824).toStringAsFixed(2)+' GB';
Uint8List digestChunk(List<int> prior,List<int> chunk)=>Uint8List.fromList(crypto.sha256.convert([...prior,...chunk]).bytes);
String joinNativePath(String parent,String child)=>parent.endsWith(Platform.pathSeparator)?parent+child:parent+Platform.pathSeparator+child;
Future<File> saveUniqueFile(File source,Directory folder,String name,{String Function()? makeSuffix})async{
  await folder.create(recursive:true);
  for(var tries=0;tries<8;tries++){
    // Prefix keeps reserved Windows device names (CON/NUL/COM...) harmless.
    final prefix=makeSuffix?.call()??randomId(8);
    if(!RegExp(r'^[a-f0-9]{16}$').hasMatch(prefix))throw ArgumentError('Invalid filename prefix');
    final dest=File(joinNativePath(folder.path,prefix+'-'+safeName(name)));
    try{await dest.create(exclusive:true);}on PathExistsException{continue;}
    try{await source.openRead().pipe(dest.openWrite(mode:FileMode.write));return dest;}
    catch(_){try{await dest.delete();}catch(_){}rethrow;}
  }
  throw StateError('Cannot create a unique destination file.');
}


class _Limited extends ByteConversionSink{
  final BytesBuilder b=BytesBuilder(copy:true);
  @override void add(List<int> bytes){if(b.length+bytes.length>150000)throw const FormatException('Pair payload too large');b.add(bytes);}
  @override void close(){}
}
class PairCode{
  final String type,sid,sdp;
  const PairCode(this.type,this.sid,this.sdp);
  Map<String,dynamic> toJson()=>{'v':1,'type':type,'sid':sid,'sdp':{'type':type,'sdp':sdp}};
  String get token=>base64Url.encode(utf8.encode(jsonEncode(toJson()))).replaceAll('=','');
  String get link=>'$origin/app/#pair=$token';
  String get compactLink{final packed=base64Url.encode(zlib.encode(utf8.encode(jsonEncode(toJson())))).replaceAll('=','');final alt='$origin/app/#cdq=$packed';return packed.length<=8192&&alt.length<link.length?alt:link;}
  static PairCode parse(String text){
    var s=text.trim();if(s.isEmpty||s.length>200256)throw const FormatException('Invalid pairing code');
    if(s.contains('://')){final u=Uri.tryParse(s);if(u==null||u.scheme!='https'||u.host!='cassettedrop.vercel.app'||u.hasPort||u.userInfo.isNotEmpty||u.hasQuery||!['/app/','/app'].contains(u.path))throw const FormatException('Not a CassetteDrop app link');s=u.fragment;}
    s=s.replaceFirst(RegExp(r'^#'),'');final compressed=s.startsWith('cdq=');if(compressed){s=s.substring(4);}else if(s.startsWith('pair=')){s=s.substring(5);}
    if(s.isEmpty||s.length>(compressed?8192:200000)||!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(s)||s.length%4==1)throw const FormatException('Invalid pairing code');
    List<int> data=base64Url.decode(base64Url.normalize(s));
    if(compressed){final sink=_Limited();final converter=ZLibDecoder().startChunkedConversion(sink);converter.add(data);converter.close();data=sink.b.takeBytes();}
    final j=jsonDecode(utf8.decode(data));
    if(j is! Map||j['v']!=1||!['offer','answer'].contains(j['type'])||j['sid'] is! String||!RegExp(r'^[a-f0-9]{32}$').hasMatch(j['sid'])||j['sdp'] is! Map||j['sdp']['type']!=j['type']||j['sdp']['sdp'] is! String||j['sdp']['sdp'].length>150000)throw const FormatException('Invalid CassetteDrop request');
    return PairCode(j['type'],j['sid'],j['sdp']['sdp']);
  }
}
/// Only RFC1918 IPv4, canonical dotted decimal. Quick pair does not use public
/// addresses, APIPA, IPv6, hostnames, STUN or TURN.
List<int>? lanIpv4Octets(String ip){
  final parts=ip.split('.');
  if(parts.length!=4)return null;
  final n=<int>[];
  for(final part in parts){final v=int.tryParse(part);if(v==null||v<0||v>255||v.toString()!=part)return null;n.add(v);}
  if(n[0]==10||(n[0]==172&&n[1]>=16&&n[1]<=31)||(n[0]==192&&n[1]==168))return n;
  return null;
}
bool sameLanSubnet(String a,String b){
  final x=lanIpv4Octets(a),y=lanIpv4Octets(b);
  return x!=null&&y!=null&&x.take(3).join('.')==y.take(3).join('.')&&a!=b;
}
Future<Map<String,String>> availableLanIpv4Labels()async{
  final result=<String,String>{};
  for(final nic in await NetworkInterface.list(type:InternetAddressType.IPv4,includeLoopback:false,includeLinkLocal:false)){
    final label=nic.name.trim();final display=label.length<=40?label:'';
    for(final addr in nic.addresses){if(lanIpv4Octets(addr.address)!=null)result[addr.address]=display;}
  }
  return result;
}
Future<List<String>> availableLanIpv4()async=>(await availableLanIpv4Labels()).keys.toList()..sort();
/// Trim only ICE candidate entries. Preserve all other SDP lines and the
/// session fingerprint. No non-host/mDNS/public/other-interface candidates.
String filterLanSdp(String sdp,String localIpv4){
  if(lanIpv4Octets(localIpv4)==null)throw StateError('Select a private LAN IPv4 address.');
  final lines=sdp.split('\n');final kept=<String>[];
  var valid=0;var normalizeDefault=false;
  for(final line in lines){
    final clean=line.trimRight();
    if(clean.startsWith('c=')){
      final fields=clean.split(RegExp(r'\s+'));
      if(fields.length!=3||fields[0]!='c=IN'||!['IP4','IP6'].contains(fields[1]))throw StateError('Invalid default ICE route. Retry Quick Pair.');
      if(fields[1]!='IP4'||(fields[2]!='0.0.0.0'&&fields[2]!=localIpv4)){
        normalizeDefault=true;
        kept.add('c=IN IP4 0.0.0.0'+(line.endsWith('\r')?'\r':''));
        continue;
      }
    }
    if(clean.startsWith('a=candidate:')){
      final fields=clean.split(RegExp(r'\s+'));
      if(fields.length<8||fields[4]!=localIpv4||fields[6]!='typ'||fields[7]!='host'||!['udp','tcp'].contains(fields[2].toLowerCase())||fields.contains('raddr')||fields.contains('rport'))continue;
      final port=int.tryParse(fields[5]);if(port==null||port<1||port>65535)continue;
      valid++;
    }
    kept.add(line);
  }
  if(valid==0)throw StateError('No host candidate for the selected LAN address. Choose the active Wi-Fi adapter and retry Quick Pair.');
  // An ICE-only SDP may advertise the discard address and port 9 until
  // candidate selection. When the engine chose another default adapter,
  // keep only the exact selected host candidates and publish that placeholder
  // rather than leaking the unrelated default endpoint.
  if(normalizeDefault){
    for(var i=0;i<kept.length;i++){
      final line=kept[i];
      if(line.startsWith('m=application ')){
        final fields=line.trimRight().split(RegExp(r'\s+'));
        if(fields.length<4||int.tryParse(fields[1])==null)throw StateError('Invalid data-channel SDP. Retry Quick Pair.');
        fields[1]='9';kept[i]=fields.join(' ')+(line.endsWith('\r')?'\r':'');
      }
    }
  }
  return kept.join('\n');
}
PairCode jsonPairCode(String json)=>PairCode.parse(base64Url.encode(utf8.encode(json)).replaceAll('=',''));
class IncomingOffer{final String id,name;final int size;const IncomingOffer(this.id,this.name,this.size);}
class ActiveTransfer{
  final String direction,id,name;final int size;final File? source;
  Directory? scratch; File? partial; RandomAccessFile? writer;
  ReceiveFolderSnapshot? customFolder;
  bool folderManual=false,folderUnknownConfirmed=false;
  int done=0,acked=0;bool accepted=false,canceled=false,finalizing=false,payloadFinished=false;
  Uint8List hash=Uint8List(32);final Stopwatch timer=Stopwatch()..start();
  ActiveTransfer(this.direction,this.id,this.name,this.size,{this.source});
  bool get payloadMoving=>!canceled&&!finalizing&&!payloadFinished&&size>0&&done<size&&(direction=='recv'||accepted);
  double get progress=>size==0?1.0:min(1.0,done/size);
  String get speed=>(done/max(.01,timer.elapsedMicroseconds/1000000)/1048576).toStringAsFixed(2)+' MiB/s';
}
/// Whole-percent visualization of acknowledged/written bytes. Final 100
/// belongs only to the controller's verified completion, not full byte count.
int? cassetteTransferPercent(ActiveTransfer? transfer,{bool pending=false,bool verified=false}){
  if(transfer!=null){if(transfer.canceled)return null;return transfer.size<=0?0:(transfer.done*100~/transfer.size).clamp(0,99).toInt();}
  return pending?0:verified?100:null;
}
class HistoryEntry{
  final String name,direction,peer,status,location;final int size,time;final String? privatePath;
  const HistoryEntry(this.name,this.direction,this.peer,this.status,this.location,this.size,this.time,{this.privatePath});
  Map<String,dynamic> toJson()=>{'name':name,'direction':direction,'peer':peer,'status':status,'location':location,'size':size,'time':time,'privatePath':privatePath};
  static HistoryEntry fromJson(Map<String,dynamic> j)=>HistoryEntry(j['name'],j['direction'],j['peer'],j['status'],j['location']??'',j['size'],j['time'],privatePath:j['privatePath']);
}
// Full proof of the exact two SDP fingerprints. The short display remains
// compatible with manual/browser pairing; Quick Pair requires SHA-256 DTLS
// fingerprints and never grants trust from the short display alone.
String? sdpFingerprintProof(String? a,String? b,{bool strict=false}){
  if(a==null||b==null)return null;
  String? extract(String value){
    final matches=RegExp(r'^a=fingerprint:.*$',multiLine:true).allMatches(value).map((m)=>m.group(0)!.trim()).toList();
    if(matches.isEmpty)return null;
    if(strict){
      final pattern=RegExp(r'^a=fingerprint:sha-256 ([0-9a-f]{2}(?::[0-9a-f]{2}){31})$',caseSensitive:false);
      final canonical=<String>{};
      for(final line in matches){final m=pattern.firstMatch(line);if(m==null)return null;canonical.add('a=fingerprint:sha-256 '+m.group(1)!.toUpperCase());}
      if(canonical.length!=1)return null;
      return canonical.single;
    }
    return matches.first;
  }
  final x=extract(a),y=extract(b);if(x==null||y==null)return null;
  final lines=[x,y]..sort();return crypto.sha256.convert(utf8.encode(lines.join('|'))).toString();
}
bool shouldRetryRememberedLoss({required bool requested,required bool foreground,required bool enabled,required String? rememberedId,required String? activeId})=>requested&&foreground&&enabled&&rememberedId!=null&&rememberedId==activeId;
class TransferController extends ChangeNotifier {
  static const nativeFiles=MethodChannel('in.cassettedrop/native_files');
  RTCPeerConnection? _pc; RTCDataChannel? _dc;
  LanPairingHost? _lanHost;
  String? quickToken; DateTime? quickExpiresAt;
  Future<void> _messages=Future.value(),_historyWrite=Future.value();
  int _epoch=0;bool _disposed=false,_helloSent=false,_helloValidated=false;
  final _trust=SessionTrustState();String _actualProof='';
  bool _cassetteVerified=false;Timer? _cassetteDoneTimer;
  int? get cassettePercent=>cassetteTransferPercent(transfer,pending:pending!=null,verified:_cassetteVerified);
  bool get animateCassette=>connected&&(transfer?.payloadMoving??false);
  void _clearCassetteCompletion(){_cassetteDoneTimer?.cancel();_cassetteDoneTimer=null;_cassetteVerified=false;}
  void _showVerifiedCassette(String message){_clearCassetteCompletion();_cassetteVerified=true;_cassetteDoneTimer=Timer(const Duration(milliseconds:1800),(){if(_disposed)return;_cassetteVerified=false;_cassetteDoneTimer=null;if(detail==message)detail='';_emit();});}
  final _rememberVault=RememberedVault();
  final _rememberReconnect=RememberedReconnect();
  RememberedRecord? _remembered,_preparedRemember;
  RememberEnrollment? _enrollment;
  Map<String,dynamic>? _earlyRemember;
  bool _foreground=true,_rememberDiscoveryDisabled=false,_rememberRequested=false,_futureAutoReceive=false,_peerRememberCapable=false,_rememberStarted=false,_rememberCommitAttempted=false,_resumeStarting=false,_quickAckComplete=false;
  String? _rememberInterface,_rememberedResumeId,_activeRememberedId;
  final _pairingArbitration=PairingArbitration();
  final _diagnostics=ConnectionDiagnostics()..record(ConnectionStage.startup);
  bool _manualDisconnect=false;
  int _diagnosticConnectedEpoch=-1;
  int _fastRetryFailures=0;
  String? _fastRetryRecordId;
  bool _rememberAnswerAttempted=false;
  void _clearFastRetry(){_fastRetryFailures=0;_fastRetryRecordId=null;}
  void _lanDiagnostic(LanPairDiagnostic stage){
    if(stage==LanPairDiagnostic.clientAnswerSending||stage==LanPairDiagnostic.hostAnswerValidated)_rememberAnswerAttempted=true;
    _trace(switch(stage){
      LanPairDiagnostic.hostListenerFailed=>ConnectionStage.hostListenerFailed,
      LanPairDiagnostic.hostExpired=>ConnectionStage.hostExpired,
      LanPairDiagnostic.hostAttemptLimit=>ConnectionStage.hostAttemptLimit,
      LanPairDiagnostic.hostPreAnswerTransport=>ConnectionStage.hostPreAnswerTransport,
      LanPairDiagnostic.hostRejectedAnswer=>ConnectionStage.hostRejectedAnswer,
      LanPairDiagnostic.hostApplyFailed=>ConnectionStage.hostApplyFailed,
      LanPairDiagnostic.hostAckFailed=>ConnectionStage.hostAckFailed,
      LanPairDiagnostic.hostAnswerValidated=>ConnectionStage.hostAnswerValidated,
      LanPairDiagnostic.hostAnswerApplied=>ConnectionStage.hostAnswerApplied,
      LanPairDiagnostic.hostAckSent=>ConnectionStage.hostAckSent,
      LanPairDiagnostic.clientTransportConnected=>ConnectionStage.clientTransportConnected,
      LanPairDiagnostic.clientChallengeAuthenticated=>ConnectionStage.clientChallengeAuthenticated,
      LanPairDiagnostic.clientOfferValidated=>ConnectionStage.clientOfferValidated,
      LanPairDiagnostic.clientAnswerValidated=>ConnectionStage.clientAnswerValidated,
      LanPairDiagnostic.clientAnswerSending=>ConnectionStage.clientAnswerSending,
      LanPairDiagnostic.clientAnswerSent=>ConnectionStage.clientAnswerSent,
      LanPairDiagnostic.clientAckReceived=>ConnectionStage.clientAckReceived,
    });
  }
  void _trace(ConnectionStage stage){if(!_disposed)_diagnostics.record(stage);}
  DiagnosticConnectionState get _diagnosticState{
    if(connected&&_trust.quickAuthenticated)return DiagnosticConnectionState.connected;
    if(_resetDrains.isNotEmpty)return DiagnosticConnectionState.closing;
    if(!_foreground)return DiagnosticConnectionState.background;
    if(_manualDisconnect)return DiagnosticConnectionState.manualDisconnected;
    if(quickToken!=null&&_lanHost?.isClaimed!=true)return DiagnosticConnectionState.waitingForScan;
    if(pairing||connected||role!=null||_resumeStarting||_pairingArbitration.explicitBusy)return DiagnosticConnectionState.pairing;
    if(_rememberReconnect.hostReady)return DiagnosticConnectionState.listening;
    if(_rememberReconnect.running)return DiagnosticConnectionState.discovering;
    return _remembered!=null?DiagnosticConnectionState.rememberedAvailable:DiagnosticConnectionState.idle;
  }
  String get connectionDiagnosticsStatus=>diagnosticStateLabel(_diagnosticState);
  String copyableConnectionDiagnostics()=>_diagnostics.snapshot(current:_diagnosticState,platform:DiagnosticPlatform.windows,version:'0.1.9+10');
  Future<void> disconnect()async{_manualDisconnect=true;_trace(ConnectionStage.explicitDisconnected);if(_remembered!=null)rememberStatus='Automatic reconnect paused. Reconnect manually or reopen CassetteDrop.';await reset(message:'Disconnected');}
  Future<void> requestRememberedReconnect()async{if(!canRequestRememberedReconnect)return;_manualDisconnect=false;_trace(ConnectionStage.reconnectRequested);_emit();await reconnectRememberedDevice();}
  final Set<Future<void>> _resetDrains={};
  Future<void> _waitForResetDrain()async{while(_resetDrains.isNotEmpty){await Future.wait(_resetDrains.toList());}}
  String? _consumedQuickToken;
  bool get canStartExplicitPairing=>!receiveFolderBusy&&!_disposed&&!connected&&pending==null&&transfer==null&&!_pairingArbitration.explicitBusy;
  QuickInviteViewState quickInviteState(String token,DateTime expiry)=>quickInviteView(token:token,expiry:expiry,now:DateTime.now(),activeToken:quickToken,consumedToken:_consumedQuickToken,authenticated:_trust.quickAuthenticated,claimed:_lanHost?.isClaimed==true);
  Future<int?> beginExplicitPairing()async{
    if(!canStartExplicitPairing)return null;
    final ticket=_pairingArbitration.beginExplicit();if(ticket==null)return null;_manualDisconnect=false;_clearFastRetry();_trace(ConnectionStage.explicitPairRequested);
    _rememberRetryTimer?.cancel();_rememberRetryTimer=null;
    // reset detaches and invalidates the prior epoch synchronously, then
    // awaits old discovery/lease cleanup before a fresh dialog or QR exists.
    try{await (()async{await reset(message:'Preparing a new Quick Pair.');await _waitForResetDrain();})().timeout(const Duration(seconds:8));}
    catch(_){_pairingArbitration.finishExplicit(ticket);throw StateError('Previous pairing did not close. Restart CassetteDrop and retry Quick Pair.');}
    return !_disposed&&_pairingArbitration.explicitCurrent(ticket)?ticket:null;
  }
  void finishExplicitPairing(int ticket){
    if(!_pairingArbitration.explicitCurrent(ticket))return;
    _pairingArbitration.finishExplicit(ticket);_trace(ConnectionStage.explicitPairEnded);_emit();
    if(canReconnectRemembered)unawaited(()async{await _waitForResetDrain();if(canReconnectRemembered)await reconnectRememberedDevice();}());
  }
  String rememberStatus='';
  Timer? _rememberTimer,_resumeTimer,_rememberRetryTimer;
  Future<void> _vaultQueue=Future.value(),_rememberQueue=Future.value();
  String? get rememberedPeerName=>_remembered?.peerName;
  bool get rememberedAutoReceive=>_remembered?.allowAutoReceive??false;
  bool get rememberedPairing=>_rememberedResumeId!=null||_resumeStarting;
  bool get rememberedDiscoveryRunning=>_rememberReconnect.running;
  bool get canReconnectRemembered=>!_manualDisconnect&&canRequestRememberedReconnect;
  bool get canRequestRememberedReconnect=>!_folderAction&&!_rememberDiscoveryDisabled&&_remembered!=null&&_foreground&&pairingSlotIdle(connected:connected,pairing:pairing,role:role,token:quickToken,starting:_resumeStarting,transferring:transfer!=null||pending!=null,explicitBusy:_pairingArbitration.explicitBusy);

  bool pairing=false,connected=false,exportToDownloads=true,notifications=false;
  final _receiveFolderBridge=ReceiveFolderBridge();
  ReceiveFolderSnapshot receiveFolder=const ReceiveFolderSnapshot.unavailable();
  bool _folderAction=false,_accepting=false;
  bool get receiveFolderBusy=>_folderAction||_accepting;
  bool get canChangeReceiveFolder=>!_pairingArbitration.explicitBusy&&!receiveFolderBusy&&!pairing&&!_resumeStarting&&pending==null&&transfer==null;
  Future<ReceiveFolderSnapshot> refreshReceiveFolder()async{
    ReceiveFolderSnapshot next;
    try{next=await _receiveFolderBridge.describe();if(Platform.isWindows&&!next.selected&&next.valid){final dir=await getDownloadsDirectory();if(dir!=null)next=ReceiveFolderSnapshot(selected:false,valid:true,location:joinNativePath(dir.path,'CassetteDrop'));}}catch(_){next=const ReceiveFolderSnapshot.unavailable();}
    if(!_disposed){receiveFolder=next;_emit();}return next;
  }
  Future<void> changeReceiveFolder({bool reset=false})async{
    if(!canChangeReceiveFolder)throw StateError('Finish pairing or transfer before changing receive location.');
    _folderAction=true;_emit();
    try{final next=reset?await _receiveFolderBridge.reset():await _receiveFolderBridge.choose();
      if(!_disposed&&next!=null){receiveFolder=next;if(reset){exportToDownloads=true;await refreshReceiveFolder();}}
    }finally{_folderAction=false;_emit();}
  }
  String status='Not connected',peer='',fingerprint='',detail='',deviceName=Platform.isAndroid?'Android':Platform.isWindows?'Windows PC':'My device';
  String? role,sid;PairCode? output;IncomingOffer? pending;ActiveTransfer? transfer;
  final List<HistoryEntry> history=[];
  String get localName{final cleaned=deviceName.replaceAll(RegExp(r'[\x00-\x1f\x7f]'),' ').trim();return cleaned.isEmpty?'My device':String.fromCharCodes(cleaned.runes.take(50));}
  bool get quickPairMode=>_trust.quickMode;
  bool get quickPairAuthenticated=>_trust.quickAuthenticated;
  bool get trustedAutoSave=>_trust.enabled;
  bool get autoSaveQuotaAvailable=>_trust.quotaAvailable;
  SessionTrustTarget? get manualTrustTarget=>pending==null&&transfer==null?_trust.manualTarget:null;
  bool get canSend=>!receiveFolderBusy&&connected&&_helloValidated&&peer.isNotEmpty&&(!_trust.quickMode||_trust.quickAuthenticated)&&pending==null&&transfer==null;
  bool get canTrust=>manualTrustTarget!=null;
  void _syncTrust(){
    _trust.updateIdentity(_epoch,sid:sid??'',peer:peer,proof:_actualProof,connected:connected,helloValidated:_helloValidated);
    if(_trust.quickProofMismatch||(_trust.quickMode&&_trust.invalidated)){_trace(ConnectionStage.proofRejected);_trust.invalidate(_epoch);unawaited(reset(message:'Secure pairing fingerprint changed. Reconnect.'));return;}
    if(_trust.quickAuthenticated){if(_diagnosticConnectedEpoch!=_epoch){_diagnosticConnectedEpoch=_epoch;_clearFastRetry();_trace(ConnectionStage.securePeerConnected);}_resumeTimer?.cancel();_resumeTimer=null;_maybeStartRemember();}
    if(_trust.quickMode&&connected&&pending==null&&transfer==null){
      status=_trust.quickAuthenticated?'Connected':'Finishing pairing…';
      detail=_trust.quickAuthenticated?(_trust.enabled?'Securely connected • auto-save on for this session.':'Securely connected • manual receive.'):'Finishing secure pairing…';
    }
  }
  // Throttle visual progress, never transfer work, ACKs or integrity checks.
  final Stopwatch _paintClock=Stopwatch()..start();
  int _lastPaintUs=-100000;
  Timer? _pendingPaint;
  static const int _paintIntervalUs=100000;
  void _emit(){_pendingPaint?.cancel();_pendingPaint=null;if(!_disposed){_lastPaintUs=_paintClock.elapsedMicroseconds;notifyListeners();}}
  void _emitProgress(){
    if(_disposed)return;
    final remaining=_paintIntervalUs-(_paintClock.elapsedMicroseconds-_lastPaintUs);
    if(remaining<=0){_emit();return;}
    _pendingPaint??=Timer(Duration(microseconds:remaining),(){_pendingPaint=null;_emit();});
  }
  void error(Object e){detail=e.toString();_emit();}
  bool _live(int ep,[RTCPeerConnection? p])=>!_disposed&&_epoch==ep&&(p==null||identical(p,_pc));
  Future<Directory> _appStorage()async=>Platform.isWindows?getApplicationSupportDirectory():getApplicationDocumentsDirectory();
  Future<File> _historyFile()async=>File(joinNativePath((await _appStorage()).path,'cassettedrop-history.json'));
  Future<void> initialize()async{
    await refreshReceiveFolder();if(_disposed)return;
    try{final f=await _historyFile();if(await f.exists()){
      final x=jsonDecode(await f.readAsString());if(x is Map){if(x['deviceName'] is String)deviceName=x['deviceName'];
      if(x['items'] is List){for(final e in (x['items'] as List).take(30)){try{history.add(HistoryEntry.fromJson(Map<String,dynamic>.from(e as Map)));}catch(_){}}}}
    }}catch(_){} 
    try{final record=await _rememberVault.load();if(_disposed){record?.erase();return;}_remembered=record;_trace(ConnectionStage.vaultReady);_trace(record!=null?ConnectionStage.rememberedRecordPresent:ConnectionStage.rememberedRecordAbsent);if(record!=null)rememberStatus='Remembered device ready.';}catch(_){_trace(ConnectionStage.vaultUnavailable);rememberStatus='Secure remembered storage unavailable.';}
    _emit();if(_remembered!=null&&_foreground)unawaited(reconnectRememberedDevice());
  }
  Future<void> _vaultTask(Future<void> Function() work){
    final task=_vaultQueue.catchError((_){}).then((_)=>work());_vaultQueue=task.catchError((_){});return task;
  }
  RememberedRecord? _cloneRemembered(RememberedRecord? record){
    if(record==null)return null;final root=record.copyRoot();
    try{return RememberedRecord.create(root:root,peerName:record.peerName,interfaceName:record.interfaceName,allowAutoReceive:record.allowAutoReceive);}
    finally{root.fillRange(0,root.length,0);}
  }
  void _abortRemember({String? message}){
    final enrollment=_enrollment,prepared=_preparedRemember,attempted=_rememberCommitAttempted;
    final previous=attempted?_cloneRemembered(_remembered):null;
    _enrollment=null;_preparedRemember=null;_rememberCommitAttempted=false;_earlyRemember=null;_rememberTimer?.cancel();_rememberTimer=null;enrollment?.close();
    if(prepared!=null||attempted){
      unawaited(_vaultTask(()async{if(attempted){await _rememberVault.restore(previous);}else{await _rememberVault.abortPreparation();}})
        .catchError((_){rememberStatus='Secure remembered storage could not be cleaned up. Forget the device before reconnecting.';_emit();})
        .whenComplete((){prepared?.erase();previous?.erase();}));
    }
    if(message!=null&&_rememberRequested){rememberStatus=message;_emit();}
  }
  Future<void> _setRememberOptions(int ep,String ip,{required bool remember,required bool futureAutoReceive})async{
    if(!_live(ep))return;_rememberRequested=remember;_futureAutoReceive=remember&&futureAutoReceive;_rememberInterface=null;
    if(remember){
      try{final name=await rememberedInterfaceNameForIp(ip);if(_live(ep))_rememberInterface=name;}catch(_){}
      if(!_live(ep))return;
      if(_rememberInterface==null){_rememberRequested=false;_futureAutoReceive=false;rememberStatus='This adapter could not be remembered. The current session still works.';_emit();}
    }
  }
  void _maybeStartRemember(){
    if(!_trust.quickAuthenticated||_rememberStarted||_disposed)return;
    _rememberStarted=true;
    if(_rememberedResumeId!=null){_resumeTimer?.cancel();_resumeTimer=null;rememberStatus='Remembered device connected.';unawaited(_rememberReconnect.stop());_emit();return;}
    if(!_peerRememberCapable){if(_rememberRequested){rememberStatus='Other device does not support remembering yet.';_emit();}return;}
    final session=sid,currentRole=role,ep=_epoch;
    if(session==null||currentRole==null||_actualProof.isEmpty)return;
    final enrollment=RememberEnrollment(sid:session,proof:_actualProof,role:currentRole,localConsent:_rememberRequested&&_rememberInterface!=null);
    _enrollment=enrollment;
    if(_rememberRequested){rememberStatus='Confirming remembered-device trust…';_emit();}
    _rememberTimer=Timer(const Duration(seconds:25),(){if(_live(ep)&&identical(_enrollment,enrollment))_abortRemember(message:'Remembered setup did not finish. This session still works.');});
    final initial=enrollment.intent();
    _rememberQueue=_rememberQueue.catchError((_){}).then((_)async{if(_live(ep)&&identical(_enrollment,enrollment))await _ctl(initial);})
      .catchError((_){if(_live(ep)&&identical(_enrollment,enrollment))_abortRemember(message:'Remembered setup could not start.');});
    final buffered=_earlyRemember;_earlyRemember=null;if(buffered!=null)unawaited(_queueRememberFrame(buffered,ep));
  }
  Future<void> _queueRememberFrame(Map<String,dynamic> frame,int ep){
    final work=_rememberQueue.catchError((_){}).then((_)async{
      final e=_enrollment;if(!_live(ep)||!_trust.quickAuthenticated||e==null)return;
      bool live()=>_live(ep)&&identical(_enrollment,e)&&_trust.quickAuthenticated;
      final reply=e.receive(frame);if(reply!=null)await _ctl(reply);
      if(!live())return;
      if(e.closed){_abortRemember(message:'Other device did not opt in. Not remembered.');return;}
      if(e.canPrepare&&!e.prepared){
        final root=e.copyRootForSecureStore();
        late final RememberedRecord record;try{record=RememberedRecord.create(root:root,peerName:peer,interfaceName:_rememberInterface!,allowAutoReceive:_futureAutoReceive);}finally{root.fillRange(0,root.length,0);}
        _preparedRemember=record;
        await _vaultTask(()=>_rememberVault.prepare(record));if(!live())return;
        await _ctl(e.markPrepared());
      }
      if(!live())return;
      if(e.canCommit&&!e.committed){
        final record=_preparedRemember;if(record==null)throw StateError('Remembered preparation missing');
        _rememberCommitAttempted=true;
        await _vaultTask(()=>_rememberVault.commit(record));if(!live())return;
        await _ctl(e.markCommitted());
      }
      if(!live())return;
      if(e.finished){
        final record=_preparedRemember;if(record==null)throw StateError('Remembered commit missing');
        _remembered?.erase();_remembered=record;_trace(ConnectionStage.rememberedRecordPresent);_activeRememberedId=record.id;_rememberDiscoveryDisabled=false;_preparedRemember=null;_rememberCommitAttempted=false;
        _rememberTimer?.cancel();_rememberTimer=null;_enrollment=null;e.close();
        rememberStatus='Device remembered in secure storage.';_emit();
      }
    }).catchError((_){if(_live(ep))_abortRemember(message:'Remembered setup failed. This session still works.');});
    _rememberQueue=work;return work;
  }
  Future<void> reconnectRememberedDevice()async{
    await _waitForResetDrain();
    final record=_remembered;if(record==null||!canReconnectRemembered||_disposed)return;
    final work=_pairingArbitration.rememberedGeneration;
    bool liveWork()=>_pairingArbitration.rememberedAllowed(work)&&!_disposed&&_foreground&&!_manualDisconnect&&!_rememberDiscoveryDisabled&&identical(_remembered,record);
    bool idle()=>liveWork()&&!_disposed&&_foreground&&identical(_remembered,record)&&canReconnectRemembered;
    await _rememberReconnect.start(record:record,stillIdle:idle,stillAllowed:liveWork,trace:(stage){if(liveWork())_trace(stage);},status:(value){if(liveWork()){rememberStatus=value;_emit();}},createLease:(ip,remoteIp)async{
      if(!idle()||!sameLanSubnet(ip,remoteIp))throw StateError('Remembered device unavailable');
      _trace(ConnectionStage.rememberedLeaseRequested);_resumeStarting=true;
      try{
        await _createQuickInvite(ip,autoSave:record.allowAutoReceive,remember:false,futureAutoReceive:false,rememberedResume:record,rememberedWork:work);
        final token=quickToken,ep=_epoch,leaseHost=_lanHost;
        if(!liveWork()||_rememberedResumeId!=record.id||token==null||leaseHost==null)throw StateError('Remembered invitation unavailable');
        _trace(ConnectionStage.rememberedLeaseCreated);return RememberedLease(token,()async{if(liveWork()&&_live(ep)&&identical(_lanHost,leaseHost)&&_rememberedResumeId==record.id&&!_quickAckComplete)await reset(message:'Remembered pairing stopped.',preserveDiscovery:true);},canReplace:()=>liveWork()&&_live(ep)&&_rememberedResumeId==record.id&&identical(_lanHost,leaseHost)&&!leaseHost.isClosed&&!leaseHost.isClaimed&&!_quickAckComplete&&!connected&&transfer==null&&pending==null);
      }finally{if(liveWork())_resumeStarting=false;}
    },joinLease:(token,ip)async{
      if(!idle())return;_trace(ConnectionStage.rememberedLeaseReceived);_resumeStarting=true;
      try{await _joinQuickInvite(token,ip,confirmed:true,autoSave:record.allowAutoReceive,remember:false,futureAutoReceive:false,rememberedResume:record,rememberedWork:work);}
      finally{if(liveWork())_resumeStarting=false;}
    });
  }
  void setForeground(bool foreground){
    if(_foreground==foreground)return;_foreground=foreground;
    if(!foreground){
      _trace(ConnectionStage.discoveryPaused);_clearFastRetry();_pairingArbitration.invalidateRemembered();
      _rememberRetryTimer?.cancel();_rememberRetryTimer=null;
      unawaited(_rememberReconnect.stop());
      if(_resumeStarting||(_rememberedResumeId!=null&&!_quickAckComplete))unawaited(reset(message:'Remembered discovery paused.'));
    }else if(canReconnectRemembered){unawaited(reconnectRememberedDevice());}
  }
  Future<void> forgetRememberedDevice()async{
    _pairingArbitration.invalidateRemembered();_rememberDiscoveryDisabled=true;_rememberRetryTimer?.cancel();_rememberRetryTimer=null;_trust.disable();_abortRemember();
    if(_resumeStarting||(_rememberedResumeId!=null&&!_quickAckComplete))await reset(message:'Remembered reconnect canceled.');
    await _rememberReconnect.stop();
    try{await _vaultTask(_rememberVault.forget);_remembered?.erase();_remembered=null;_trace(ConnectionStage.rememberedRecordAbsent);rememberStatus='Remembered device forgotten.';_emit();}
    catch(_){rememberStatus='Could not erase the secure remembered record. It is not safe to claim it is forgotten.';_emit();throw StateError('Secure storage could not erase this record.');}
  }
  void _persist(){final data=jsonEncode({'deviceName':localName,'items':history.map((e)=>e.toJson()).toList()});
    _historyWrite=_historyWrite.catchError((_){}).then((_)async{try{final f=await _historyFile();final part=File(f.path+'.new');await part.writeAsString(data,flush:true);await part.rename(f.path);}catch(_){}});}
  void setName(String n){deviceName=n;_persist();_emit();}
  void clearHistory(){history.clear();_persist();_emit();}
  void trustForSession(bool enabled,{SessionTrustTarget? target,bool fingerprintMatched=false}){
    if(!enabled){_trust.disable();if(_trust.quickMode&&connected&&pending==null&&transfer==null)detail='Securely connected • auto-save off.';_emit();return;}
    if(pending!=null||transfer!=null)throw StateError('Finish current transfer before changing trust.');
    _trust.grantManual(target,fingerprintMatched:fingerprintMatched);_emit();
  }
  Future<void> setNotifications(bool enabled)async{if(!enabled){notifications=false;_emit();return;}try{notifications=(await nativeFiles.invokeMethod<bool>('requestNotifications'))??false;}catch(_){notifications=false;} _emit();}
  void _notify(String event){if(notifications){unawaited(nativeFiles.invokeMethod<dynamic>('showTransferNotification',{'event':event}).then<void>((_){}).catchError((_){ }));}}
  void _record(ActiveTransfer t,String st,{String location='',String? privatePath}){
    history.insert(0,HistoryEntry(t.name,t.direction,peer.isEmpty?'Peer':peer,st,location,t.size,DateTime.now().millisecondsSinceEpoch,privatePath:privatePath));if(history.length>30)history.removeRange(30,history.length);_persist();}
  Future<void> reset({String message='Disconnected',bool preserveDiscovery=false,bool reconnectAfter=false,bool transientPreAnswer=false})async{
    final drain=Completer<void>();_resetDrains.add(drain.future);_trace(reconnectAfter?ConnectionStage.linkLost:preserveDiscovery?ConnectionStage.rememberedCleanup:ConnectionStage.resetRequested);
    try{
    _clearCassetteCompletion();_rememberRetryTimer?.cancel();_rememberRetryTimer=null;
    final priorRecord=_remembered;
    final retry=shouldRetryRememberedLoss(requested:reconnectAfter,foreground:_foreground,enabled:!_rememberDiscoveryDisabled&&!_manualDisconnect,rememberedId:priorRecord?.id,activeId:_rememberedResumeId??_activeRememberedId);
    final fast=retry&&eligibleRememberedPreAnswerRetry(transient:transientPreAnswer,sameRecord:priorRecord!=null&&_rememberedResumeId==priorRecord.id,foreground:_foreground,allowed:!_manualDisconnect&&!_rememberDiscoveryDisabled&&!_pairingArbitration.explicitBusy,answerAttempted:_rememberAnswerAttempted,acknowledged:_quickAckComplete,connected:connected,activeTransfer:transfer!=null||pending!=null);
    Duration retryDelay=const Duration(seconds:15);
    if(fast){final retryId=priorRecord!.id;if(_fastRetryRecordId!=retryId){_fastRetryRecordId=retryId;_fastRetryFailures=0;}_fastRetryFailures=(_fastRetryFailures+1).clamp(1,6).toInt();retryDelay=rememberedPreAnswerRetryDelay(_fastRetryFailures,windows:true);}
    if(!preserveDiscovery){_pairingArbitration.invalidateRemembered();_resumeStarting=false;}
    final retryGeneration=_pairingArbitration.rememberedGeneration;
    // Detach prior RTC state before stopping discovery callbacks that may reset it.
    _abortRemember();_resumeTimer?.cancel();_resumeTimer=null;_rememberRequested=false;_futureAutoReceive=false;_rememberStarted=false;_peerRememberCapable=false;_rememberInterface=null;_rememberedResumeId=null;_activeRememberedId=null;_quickAckComplete=false;_rememberAnswerAttempted=false;
    if(transfer?.finalizing==true){if(!preserveDiscovery)unawaited(_rememberReconnect.stop());connected=false;_helloValidated=false;_trust.invalidate(_epoch);status='Saving verified file';detail='Connection ended; saving verified file locally.';_emit();return;}
    _epoch++;final resetEpoch=_epoch;final host=_lanHost;_lanHost=null;quickToken=null;quickExpiresAt=null;_consumedQuickToken=null;pairing=false;connected=false;_trust.reset(_epoch);_actualProof='';fingerprint='';_helloSent=false;_helloValidated=false;
    final dc=_dc,p=_pc;_dc=null;_pc=null;role=null;sid=null;output=null;pending=null;
    final t=transfer;transfer=null;if(t!=null){t.canceled=true;_record(t,'Interrupted');}
    peer='';status='Not connected';detail=message;_emit();
    if(!preserveDiscovery)await _rememberReconnect.stop();
    try{await host?.close();}catch(_){}try{await dc?.close();}catch(_){}try{await p?.close();}catch(_){}try{await p?.dispose();}catch(_){}
    if(t!=null)await _cleanup(t);if(_live(resetEpoch))_messages=Future.value();
    if(retry&&_live(resetEpoch)&&identical(_remembered,priorRecord)&&canReconnectRemembered){
      _trace(fast?ConnectionStage.preAnswerRetryScheduled:ConnectionStage.normalRetryScheduled);
      _rememberRetryTimer=Timer(retryDelay,(){_rememberRetryTimer=null;if(_live(resetEpoch)&&_pairingArbitration.rememberedAllowed(retryGeneration)&&identical(_remembered,priorRecord)&&canReconnectRemembered)unawaited(reconnectRememberedDevice());});
    }
    }finally{_resetDrains.remove(drain.future);drain.complete();_emit();}
  }
  Future<RTCPeerConnection> _newPeer(int ep,{bool localOnly=false})async{
    final p=await createPeerConnection({'iceServers':localOnly?[]:[{'urls':'stun:stun.l.google.com:19302'}]},{});
    if(!_live(ep)){await p.close();await p.dispose();throw StateError('Pairing canceled');}
    _pc=p;p.onDataChannel=(ch){if(_live(ep,p))_bind(ch,ep);};
    p.onConnectionState=(s){if(!_live(ep,p))return;
      if(s==RTCPeerConnectionState.RTCPeerConnectionStateFailed||s==RTCPeerConnectionState.RTCPeerConnectionStateDisconnected||s==RTCPeerConnectionState.RTCPeerConnectionStateClosed){
        _trace(s==RTCPeerConnectionState.RTCPeerConnectionStateFailed?ConnectionStage.peerConnectionFailed:s==RTCPeerConnectionState.RTCPeerConnectionStateDisconnected?ConnectionStage.peerConnectionDisconnected:ConnectionStage.peerConnectionClosed);
        unawaited(reset(message:'Direct connection lost. Check Wi-Fi/network and pair again.',reconnectAfter:true,transientPreAnswer:s!=RTCPeerConnectionState.RTCPeerConnectionStateClosed));
      }else if(s==RTCPeerConnectionState.RTCPeerConnectionStateConnecting){status='Connecting…';_emit();}
    };return p;
  }
  Future<RTCSessionDescription> _gather(RTCPeerConnection p,int ep,RTCSessionDescription d)async{
    final done=Completer<void>();
    p.onIceGatheringState=(s){if(s==RTCIceGatheringState.RTCIceGatheringStateComplete&&!done.isCompleted)done.complete();};
    await p.setLocalDescription(d);
    if(p.iceGatheringState==RTCIceGatheringState.RTCIceGatheringStateComplete&&!done.isCompleted)done.complete();
    await Future.any([done.future,Future<void>.delayed(const Duration(seconds:9))]);
    if(!_live(ep,p))throw StateError('Pairing canceled');
    final local=await p.getLocalDescription();if(local==null||local.sdp==null||!RegExp(r'^a=candidate:',multiLine:true).hasMatch(local.sdp!))throw const LanPairingException('No direct route. Try same Wi-Fi. No relay is configured.',kind:LanFailureKind.transport);
    return local;
  }
  Future<void> createInvite()async{
    if(pairing||transfer!=null||pending!=null)throw StateError('Finish the current action first.');
    await reset(message:'');final ep=_epoch;role='offer';sid=randomId();pairing=true;status='Creating invite…';_emit();
    try{final p=await _newPeer(ep);final init=RTCDataChannelInit()..ordered=true;
      _bind(await p.createDataChannel('cassettedrop',init),ep);
      final d=await _gather(p,ep,await p.createOffer(dataChannelOnlySdpConstraints));if(!_live(ep,p))return;
      output=PairCode('offer',sid!,d.sdp!);status='Waiting for answer';detail='Scan or share this private invite.';pairing=false;_emit();
    }catch(e){if(_live(ep))await reset(message:e.toString());}
  }
  Future<void> pairWith(PairCode code)async{
    if(pairing||transfer!=null||pending!=null)throw StateError('Finish current action first.');
    if(code.type=='answer'){
      final p=_pc;if(role!='offer'||sid!=code.sid||p==null||connected)throw StateError('This answer belongs to another invite.');
      final ep=_epoch;pairing=true;status='Connecting…';_emit();
      try{await p.setRemoteDescription(RTCSessionDescription(code.sdp,'answer'));if(!_live(ep,p))return;pairing=false;_emit();await _calculateFingerprint(ep);}
      catch(e){if(_live(ep))await reset(message:e.toString());}return;
    }
    await reset(message:'');final ep=_epoch;role='answer';sid=code.sid;pairing=true;status='Creating answer…';_emit();
    try{final p=await _newPeer(ep);await p.setRemoteDescription(RTCSessionDescription(code.sdp,'offer'));
      final d=await _gather(p,ep,await p.createAnswer(dataChannelOnlySdpConstraints));if(!_live(ep,p))return;
      output=PairCode('answer',code.sid,d.sdp!);status=connected?'Connected':'Waiting for peer';detail='Send this answer back to the inviter.';pairing=false;_emit();await _calculateFingerprint(ep);
    }catch(e){if(_live(ep))await reset(message:e.toString());}
  }
  Future<void> createQuickInvite(String localIpv4,{bool autoSave=false,bool remember=false,bool futureAutoReceive=false})=>_createQuickInvite(localIpv4,autoSave:autoSave,remember:remember,futureAutoReceive:futureAutoReceive);
  Future<void> _createQuickInvite(String localIpv4,{required bool autoSave,required bool remember,required bool futureAutoReceive,RememberedRecord? rememberedResume,int? rememberedWork})async{
    if(!Platform.isWindows)throw UnsupportedError('Quick pairing is hosted by Windows in this preview.');
    if(rememberedResume!=null&&(rememberedWork==null||!_pairingArbitration.rememberedAllowed(rememberedWork)))throw StateError('Remembered attempt canceled.');
    if(pairing||transfer!=null||pending!=null)throw StateError('Finish the current action first.');
    final clearing=reset(message:'',preserveDiscovery:rememberedResume!=null);final ep=_epoch;
    try{await clearing.timeout(const Duration(seconds:4));}on TimeoutException{throw StateError('Previous connection did not close. Retry or restart CassetteDrop.');}
    if(!_live(ep))return;
    role='offer';sid=randomId();_trust.beginQuick(ep,autoSave:autoSave);_rememberedResumeId=rememberedResume?.id;pairing=true;status='Checking selected LAN address…';_emit();
    try{
      await (()async{
      if(!(await availableLanIpv4()).contains(localIpv4))throw StateError('This local LAN address is no longer available. Select the active Wi-Fi adapter.');
      if(!_live(ep))return;_trace(ConnectionStage.localRouteReady);
      await _setRememberOptions(ep,localIpv4,remember:remember,futureAutoReceive:futureAutoReceive);if(!_live(ep))return;
      status='Creating local connection…';_emit();
      final p=await _newPeer(ep,localOnly:true);final init=RTCDataChannelInit()..ordered=true;
      final dc=await p.createDataChannel('cassettedrop',init);if(!_live(ep,p)){await dc.close();return;}_bind(dc,ep);
      status='Gathering local Wi-Fi route…';_emit();
      final offerDescription=await p.createOffer(dataChannelOnlySdpConstraints);if(!_live(ep,p))return;
      final desc=await _gather(p,ep,offerDescription);if(!_live(ep,p))return;
      final offer=PairCode('offer',sid!,filterLanSdp(desc.sdp!,localIpv4));
      status='Starting private invitation…';_emit();
      String? expectedQuickProof;bool transientHostFailure=false;
      final host=await LanPairingHost.start(localIpv4:localIpv4,offer:jsonEncode(offer.toJson()),onAnswer:(raw)async{
        if(!_live(ep,p)||connected)throw StateError('Quick pairing session ended.');
        final answer=jsonPairCode(raw);if(answer.type!='answer'||answer.sid!=sid)throw StateError('Wrong quick pairing session.');_trace(ConnectionStage.invitationAuthenticated);
        expectedQuickProof=sdpFingerprintProof(offer.sdp,answer.sdp,strict:true);if(expectedQuickProof==null)throw StateError('Missing or invalid secure DTLS fingerprint.');
        pairing=true;status='Connecting…';_emit();
        await p.setRemoteDescription(RTCSessionDescription(answer.sdp,'answer'));if(!_live(ep,p))throw StateError('Pairing canceled.');
        await _calculateFingerprint(ep);if(!_live(ep,p))throw StateError('Pairing canceled.');pairing=false;_emit();
      },diagnostic:(stage){if(_live(ep,p)){_lanDiagnostic(stage);transientHostFailure=stage==LanPairDiagnostic.hostPreAnswerTransport||stage==LanPairDiagnostic.hostListenerFailed;}},onError:(_){if(_live(ep,p))unawaited(reset(message:'Quick pair could not complete. Check same Wi-Fi and retry Quick Pair.',reconnectAfter:rememberedResume!=null,transientPreAnswer:transientHostFailure));});
      if(!_live(ep,p)){await host.close();return;}
      _lanHost=host;quickToken=host.token;quickExpiresAt=host.expiresAt;_trace(ConnectionStage.invitationReady);
      pairing=false;status='Waiting for phone';detail=rememberedResume!=null?'Waiting for authenticated remembered peer.':'Scan the private quick-pair QR on Android. It expires automatically.';_emit();
      unawaited(host.done.then<void>((_){
        if(!_live(ep,p)||!identical(_lanHost,host))return;
        final usedToken=quickToken;_lanHost=null;quickToken=null;quickExpiresAt=null;
        if(host.completedSuccessfully&&expectedQuickProof!=null&&sid==offer.sid){
          _consumedQuickToken=usedToken;_quickAckComplete=true;_trace(ConnectionStage.lanAcknowledged);_trust.completeQuick(ep,offer.sid,expectedQuickProof!);_syncTrust();_emit();if(!_trust.quickAuthenticated&&_live(ep,p))_resumeTimer=Timer(const Duration(seconds:15),(){if(_live(ep,p)&&!_trust.quickAuthenticated){_trace(ConnectionStage.pairingTimeout);unawaited(reset(message:'Quick Pair connection timed out. Retry on the same Wi-Fi.',reconnectAfter:rememberedResume!=null));}});
        }else{_trace(ConnectionStage.invitationFailed);unawaited(reset(message:'Quick pair did not finish securely. Create a new invite.',reconnectAfter:rememberedResume!=null));}
      }).catchError((_){if(_live(ep,p)&&!connected)unawaited(reset(message:'Quick pair ended. Retry Quick Pair.',reconnectAfter:rememberedResume!=null));}));
      })().timeout(const Duration(seconds:20));
    }catch(e){
      if(!_live(ep))return;
      _trace(e is TimeoutException?ConnectionStage.pairingTimeout:ConnectionStage.invitationFailed);
      final message=e is TimeoutException?'Quick pair timed out at $status Check the selected Wi-Fi adapter, then retry Quick Pair.':e.toString().replaceFirst('Bad state: ','');
      // reset increments the epoch before awaiting close. Any late connection
      // or LAN host from the timed-out attempt is closed by its epoch checks.
      unawaited(reset(message:message,reconnectAfter:rememberedResume!=null,transientPreAnswer:e is TimeoutException||(e is LanPairingException&&e.kind==LanFailureKind.transport)));
      throw StateError(message);
    }
  }
  Future<void> joinQuickInvite(String token,String localIpv4,{required bool confirmed,bool autoSave=false,bool remember=false,bool futureAutoReceive=false})=>_joinQuickInvite(token,localIpv4,confirmed:confirmed,autoSave:autoSave,remember:remember,futureAutoReceive:futureAutoReceive);
  Future<void> _joinQuickInvite(String token,String localIpv4,{required bool confirmed,required bool autoSave,required bool remember,required bool futureAutoReceive,RememberedRecord? rememberedResume,int? rememberedWork})async{
    if(!Platform.isAndroid)throw UnsupportedError('Quick-pair scanning is supported on Android in this preview.');
    if(!confirmed)throw StateError('Review and confirm this private LAN invite first.');
    if(rememberedResume!=null&&(rememberedWork==null||!_pairingArbitration.rememberedAllowed(rememberedWork)))throw StateError('Remembered attempt canceled.');
    if(pairing||transfer!=null||pending!=null)throw StateError('Finish the current action first.');
    final invite=LanPairingClient.inspect(token);
    if(!sameLanSubnet(localIpv4,invite.host)||!(await availableLanIpv4()).contains(localIpv4))throw StateError('Windows and phone must use the same private /24 Wi-Fi network.');
    if(rememberedWork!=null&&!_pairingArbitration.rememberedAllowed(rememberedWork))throw StateError('Remembered attempt canceled.');
    final clearing=reset(message:'',preserveDiscovery:rememberedResume!=null);final ep=_epoch;await clearing;if(!_live(ep))return;_trace(ConnectionStage.localRouteReady);_trust.beginQuick(ep,autoSave:autoSave);_rememberedResumeId=rememberedResume?.id;pairing=true;status='Connecting to Windows…';_emit();
    String? expectedQuickProof;
    try{
      await _setRememberOptions(ep,localIpv4,remember:remember,futureAutoReceive:futureAutoReceive);if(!_live(ep))return;
      await LanPairingClient.exchange(token,(raw)async{
        if(!_live(ep))throw StateError('Quick pairing canceled.');
        final offer=jsonPairCode(raw);if(offer.type!='offer')throw StateError('Invalid quick-pair offer.');_trace(ConnectionStage.invitationAuthenticated);
        role='answer';sid=offer.sid;
        _trace(ConnectionStage.peerPrepareStarted);
        final RTCPeerConnection p;
        try{p=await _newPeer(ep,localOnly:true);_trace(ConnectionStage.peerPrepared);}catch(_){if(!_live(ep))rethrow;_trace(ConnectionStage.peerPrepareFailed);throw const LanPairingException('Local peer preparation failed. Retry Quick Pair.',kind:LanFailureKind.transport);}
        _trace(ConnectionStage.remoteDescriptionStarted);
        try{await p.setRemoteDescription(RTCSessionDescription(offer.sdp,'offer'));if(!_live(ep,p))throw StateError('Pairing canceled.');_trace(ConnectionStage.remoteDescriptionApplied);}catch(_){_trace(ConnectionStage.remoteDescriptionFailed);rethrow;}
        _trace(ConnectionStage.answerCreateStarted);
        final RTCSessionDescription created;
        try{created=await p.createAnswer(dataChannelOnlySdpConstraints);if(!_live(ep,p))throw StateError('Pairing canceled.');_trace(ConnectionStage.answerCreated);}catch(_){if(!_live(ep,p))rethrow;_trace(ConnectionStage.answerCreateFailed);throw const LanPairingException('Local answer creation failed. Retry Quick Pair.',kind:LanFailureKind.transport);}
        _trace(ConnectionStage.iceGatherStarted);
        final RTCSessionDescription desc;
        try{desc=await _gather(p,ep,created);if(!_live(ep,p))throw StateError('Pairing canceled.');_trace(ConnectionStage.iceGathered);}catch(e){if(!_live(ep,p))rethrow;_trace(ConnectionStage.iceGatherFailed);if(e is LanPairingException)rethrow;if(e is TimeoutException)throw const LanPairingException('Local ICE gathering timed out.',kind:LanFailureKind.transport);rethrow;}
        _trace(ConnectionStage.routeFilterStarted);
        final PairCode answer;
        try{answer=PairCode('answer',offer.sid,filterLanSdp(desc.sdp!,localIpv4));_trace(ConnectionStage.routeFilterReady);}catch(_){_trace(ConnectionStage.routeFilterRejected);rethrow;}
        expectedQuickProof=sdpFingerprintProof(offer.sdp,answer.sdp,strict:true);if(expectedQuickProof==null)throw StateError('Missing or invalid secure DTLS fingerprint.');
        return jsonEncode(answer.toJson());
      },localIpv4:localIpv4,confirmed:true,diagnostic:(stage){if(_live(ep))_lanDiagnostic(stage);});
      if(!_live(ep))return;
      if(expectedQuickProof==null||sid==null)throw StateError('Secure pairing did not produce a fingerprint.');
      _quickAckComplete=true;_trace(ConnectionStage.lanAcknowledged);_trust.completeQuick(ep,sid!,expectedQuickProof!);pairing=false;status=connected?'Finishing pairing…':'Connecting…';detail='Finishing secure pairing…';_syncTrust();_emit();await _calculateFingerprint(ep);
      if(!_trust.quickAuthenticated&&_live(ep))_resumeTimer=Timer(const Duration(seconds:15),(){if(_live(ep)&&!_trust.quickAuthenticated){_trace(ConnectionStage.pairingTimeout);unawaited(reset(message:'Quick Pair connection timed out. Retry on the same Wi-Fi.',reconnectAfter:rememberedResume!=null));}});
    }catch(e){if(_live(ep)){_trace(ConnectionStage.invitationFailed);await reset(message:e is LanPairingException?e.message:'Quick Pair connection failed. Retry with a new QR on the same Wi-Fi.',reconnectAfter:rememberedResume!=null,transientPreAnswer:e is LanPairingException&&e.kind==LanFailureKind.transport);}}
  }
  void _bind(RTCDataChannel ch,int ep){if(!_live(ep))return;_dc=ch;ch.bufferedAmountLowThreshold=windowSize~/2;
    ch.onDataChannelState=(s){if(!_live(ep)||!identical(_dc,ch))return;if(s==RTCDataChannelState.RTCDataChannelOpen)unawaited(_opened(ch,ep));if(s==RTCDataChannelState.RTCDataChannelClosed){_trace(ConnectionStage.dataChannelClosed);unawaited(reset(message:'Peer disconnected.',reconnectAfter:true,transientPreAnswer:true));}};
    ch.onMessage=(m){if(!_live(ep)||!identical(_dc,ch))return;_messages=_messages.then((_)async{if(_live(ep)&&identical(_dc,ch))await _onMessage(m,ep);}).catchError((Object e,StackTrace st)async{if(_live(ep)){try{await _ctl({'t':'cancel','reason':'Transfer protocol error'});}catch(_){}await _abort('Transfer failed: $e');}});};
    if(ch.state==RTCDataChannelState.RTCDataChannelOpen)unawaited(_opened(ch,ep));
  }
  Future<void> _opened(RTCDataChannel ch,int ep)async{if(!_live(ep)||!identical(_dc,ch)||_helloSent)return;_helloSent=true;connected=true;_trace(ConnectionStage.dtlsChannelOpen);status=_trust.quickMode?'Finishing pairing…':'Connected';pairing=false;detail=_trust.quickMode?'Finishing secure pairing…':'Connected. Compare fingerprints only if enabling manual auto-save.';_syncTrust();_emit();try{await _ctl({'t':'hello','name':localName,'sid':sid,'capabilities':[rememberedCapability]});await _calculateFingerprint(ep);}catch(e){if(_live(ep))await reset(message:e.toString());}}
  Future<void> _calculateFingerprint(int ep)async{
    final p=_pc;if(p==null)return;final a=await p.getLocalDescription(),b=await p.getRemoteDescription();if(!_live(ep,p))return;
    if(a?.sdp==null||b?.sdp==null)return;
    final proof=sdpFingerprintProof(a!.sdp,b!.sdp,strict:_trust.quickMode);
    if(proof==null){if(_trust.quickMode)await reset(message:'Secure DTLS fingerprint could not be verified; reconnect.');return;}
    _actualProof=proof;
    final f=proof.substring(0,12).toUpperCase();
    fingerprint=f.substring(0,4)+' · '+f.substring(4,8)+' · '+f.substring(8,12);
    _syncTrust();_emit();
  }
  Future<void> _ctl(Map<String,dynamic> m)async{final ch=_dc;if(ch==null||ch.state!=RTCDataChannelState.RTCDataChannelOpen)throw StateError('Peer not connected.');await ch.send(RTCDataChannelMessage(jsonEncode(m)));}
  Future<void> offerFile(File file)async{
    if(!canSend)throw StateError('Pair with a peer first.');final ep=_epoch,s=await file.length();
    if(s>maximumFileSize)throw StateError('Native preview limit: 2 GiB.');
    if(!_live(ep)||!canSend)throw StateError('Connection changed.');
    final t=ActiveTransfer('send',randomId(),safeName(file.path.split(Platform.pathSeparator).last),s,source:file);
    _clearCassetteCompletion();transfer=t;detail='Waiting for '+peer+' to accept '+t.name;_emit();
    try{await _ctl({'t':'offer','id':t.id,'name':t.name,'size':s});}catch(e){await _abort(e.toString());rethrow;}
  }
  Future<void> _sendFile(ActiveTransfer t,int ep)async{
    RandomAccessFile? input;try{input=await t.source!.open();int offset=0;t.timer.reset();
      while(offset<t.size){if(t.canceled||!_live(ep)||!identical(t,transfer))return;
        final blocked=Stopwatch()..start();
        while(offset-t.acked>=windowSize||await _dc!.getBufferedAmount()>windowSize){
          if(t.canceled||!_live(ep)||!identical(t,transfer))return;
          if(blocked.elapsed>const Duration(seconds:30))throw StateError('Peer stopped responding.');
          await Future<void>.delayed(const Duration(milliseconds:12));
        }
        final bytes=await input.read(min(chunkSize,t.size-offset));if(bytes.isEmpty)throw StateError('Source changed.');
        if(t.canceled||!_live(ep)||!identical(t,transfer))return;t.hash=digestChunk(t.hash,bytes);
        final ch=_dc;if(ch==null)throw StateError('Connection lost.');
        await ch.send(RTCDataChannelMessage.fromBinary(bytes));offset+=bytes.length;
      }
      if(t.canceled||!_live(ep)||!identical(t,transfer))return;
      t.payloadFinished=true;detail='Verifying '+t.name;_emit();await _ctl({'t':'end','id':t.id,'hash':hex(t.hash)});
      Timer(const Duration(seconds:30),(){if(_live(ep)&&identical(t,transfer))unawaited(cancel(message:'Peer did not confirm completion.'));});
    }catch(e){if(_live(ep)&&identical(t,transfer))await cancel(message:'Send failed: $e');}
    finally{try{await input?.close();}catch(_){}}
  }
  Future<void> accept({bool automatic=false,String? confirmedOfferId,String? confirmedFolderGeneration})async{
    final p=pending,ep=_epoch;if(p==null||transfer!=null||_accepting||_folderAction)return;
    if(p.size>maximumFileSize){await reject('File exceeds 2 GiB receiver limit.');return;}
    _accepting=true;_emit();
    Directory? scratch;RandomAccessFile? writer;
    try{
      // Re-query the actual chosen folder immediately before temp allocation;
      // no stale permission or capacity assumption can accept an incoming file.
      final folder=await refreshReceiveFolder();
      if(!_live(ep)||!identical(p,pending)||transfer!=null)return;
      if(!folder.valid){await reject('Receive location unavailable. Choose a folder or reset to Downloads in Settings.');return;}
      final confirmed=confirmedOfferId==p.id&&confirmedFolderGeneration!=null&&confirmedFolderGeneration==folder.generation;
      if(folder.selected){
        final plan=folder.preflight(p.size,automatic:automatic,confirmed:confirmed);
        if(plan==null||plan.outcome!=CapacityOutcome.ready){
          if(folder.unknownDestination&&folder.valid&&folder.localProvider&&(plan?.reason==CapacityReason.destinationCapacityUnknown)){
            detail='Selected folder capacity cannot be verified. Review this exact incoming file before saving.';_emit();return;
          }
          await reject('Selected receive folder cannot safely accept this file. Check permission, free space and filesystem, then retry.');return;
        }
      }
      if(automatic&&!_trust.reserveAutoReceive(p.size)){detail='Auto-save session limit reached. Review this incoming file.';_emit();return;}
      scratch=await (await getTemporaryDirectory()).createTemp('cassettedrop-');final part=File(joinNativePath(scratch.path,'incoming.part'));writer=await part.open(mode:FileMode.write);
      if(!_live(ep)||!identical(p,pending)||transfer!=null){await writer.close();await scratch.delete(recursive:true);return;}
      final t=ActiveTransfer('recv',p.id,p.name,p.size)..partial=part..writer=writer..scratch=scratch;
      t.customFolder=folder.selected?folder:null;t.folderManual=!automatic;t.folderUnknownConfirmed=confirmed;
      transfer=t;pending=null;detail='Receiving '+t.name;_emit();await _ctl({'t':'accept','id':t.id});
    }catch(e){try{await writer?.close();}catch(_){}try{await scratch?.delete(recursive:true);}catch(_){}if(_live(ep)){if(transfer?.id==p.id)await cancel(message:'Cannot save file.');else if(identical(p,pending))await reject('Cannot prepare storage.');}}
    finally{_accepting=false;_emit();}
  }
  Future<void> reject([String reason='Receiver declined'])async{final p=pending;if(p==null)return;pending=null;detail=reason;_emit();try{await _ctl({'t':'reject','id':p.id,'reason':reason});}catch(e){error(e);}}
  Future<void> cancel({String message='Transfer canceled.'})async{final t=transfer;if(t==null){if(pending!=null)await reject(message);return;}if(t.finalizing){detail='Saving verified file; wait for completion.';_emit();return;}t.canceled=true;_emit();try{await _ctl({'t':'cancel','id':t.id});}catch(_){}await _abort(message);}
  Future<void> _cleanup(ActiveTransfer t)async{try{await t.writer?.close();}catch(_){} t.writer=null;try{await t.scratch?.delete(recursive:true);}catch(_){}}
  Future<void> _abort(String reason)async{_clearCassetteCompletion();final t=transfer;transfer=null;pending=null;if(t!=null){t.canceled=true;_record(t,'Interrupted');await _cleanup(t);}detail=reason;_emit();}
  Future<void> _finish(ActiveTransfer t,String message,{String location='',String? privatePath})async{if(!identical(t,transfer))return;_record(t,'Verified',location:location,privatePath:privatePath);transfer=null;pending=null;detail=message;_showVerifiedCassette(message);_notify('complete');_emit();await _cleanup(t);}
  Future<String> _exportVerified(File f,String name)async{
    if(Platform.isWindows){final downloads=await getDownloadsDirectory();if(downloads==null)throw StateError('Windows Downloads folder not available.');final saved=await saveUniqueFile(f,Directory(joinNativePath(downloads.path,'CassetteDrop')),name);return saved.path;}
    if(!Platform.isAndroid)throw UnsupportedError('Downloads export only on supported Android and Windows.');
    final result=await nativeFiles.invokeMapMethod<String,dynamic>('saveVerifiedDownload',{'path':f.absolute.path,'name':safeName(name)});
    if(result==null||result['uri'] is! String)throw StateError('Downloads export not confirmed.');
    return (result['location']??'Downloads/CassetteDrop').toString()+' / '+(result['name']??name).toString();
  }
  Future<File> _keepPrivate(File f,String name)async{
    final dir=Directory(joinNativePath((await _appStorage()).path,'cassettedrop-received'));return saveUniqueFile(f,dir,name);
  }
  Future<void> exportHistory(HistoryEntry h)async{
    if(h.privatePath==null)throw StateError('No app-private copy.');
    final docs=await _appStorage(),f=File(h.privatePath!);
    final expected=Directory(joinNativePath(docs.absolute.path,'cassettedrop-received'));
    if(!await f.exists()||!await expected.exists()||await f.parent.resolveSymbolicLinks()!=await expected.resolveSymbolicLinks())throw StateError('App-private file unavailable.');
    if(await FileSystemEntity.type(f.path,followLinks:false)!=FileSystemEntityType.file)throw StateError('Saved file is not a regular file.');
    final temp=await (await getTemporaryDirectory()).createTemp('cassettedrop-export-');
    try{final copy=await f.copy(temp.path+'/verified');detail='Exporting…';_emit();detail='Exported to '+await _exportVerified(copy,h.name);_emit();}
    finally{try{await temp.delete(recursive:true);}catch(_){}}
  }
  Future<void> _saveIncoming(ActiveTransfer t,int ep)async{
    final part=t.partial;if(part==null)throw StateError('Missing incoming file.');
    t.finalizing=true;_emit();await t.writer?.flush();await t.writer?.close();t.writer=null;
    if(t.canceled||!_live(ep)||!identical(t,transfer))return;
    String location;String? privatePath;
    if(t.customFolder!=null){
      try{
        location=await _receiveFolderBridge.save(folder:t.customFolder!,id:t.id,path:part.absolute.path,name:t.name,size:t.size,manual:t.folderManual,unknownCapacityConfirmed:t.folderUnknownConfirmed);
      }catch(_){
        // Explicitly disclosed recovery, never a silent Downloads fallback,
        // never a success ACK or 100% in the failed destination.
        if(!_live(ep)||!identical(t,transfer))return;
        String message='Selected folder save failed. No file was exported.';
        try{final f=await _keepPrivate(part,t.name);privatePath=f.path;message+=' Verified private recovery copy: '+f.path;}
        catch(_){message+=' No recovery copy could be retained. Retry the transfer.';}
        if(!_live(ep)||!identical(t,transfer))return;
        try{await _ctl({'t':'cancel','id':t.id});}catch(_){}
        _clearCassetteCompletion();_record(t,'Export failed',location:privatePath??'Not saved',privatePath:privatePath);
        transfer=null;pending=null;detail=message;_emit();await _cleanup(t);
        if(!connected)await reset(message:message);
        return;
      }
    }else if(exportToDownloads){try{location=await _exportVerified(part,t.name);}catch(_){final f=await _keepPrivate(part,t.name);privatePath=f.path;location='App-private recovery (Downloads export failed): '+f.path;}}
    else{final f=await _keepPrivate(part,t.name);privatePath=f.path;location='App-private storage: '+f.path;}
    if(t.canceled||!_live(ep)||!identical(t,transfer))return;
    bool acknowledged=false;try{await _ctl({'t':'complete','id':t.id,'hash':hex(t.hash)});acknowledged=true;}catch(_){}
    final message='Received verified: '+t.name+' · '+location+(acknowledged?'':' · Peer confirmation unavailable');
    await _finish(t,message,location:location,privatePath:privatePath);
    if(!connected)await reset(message:message);
  }
  Future<void> _onMessage(RTCDataChannelMessage event,int ep)async{
    if(event.isBinary){final bytes=event.binary,t=transfer;
      if(t==null||t.direction!='recv'||t.canceled||bytes.isEmpty||bytes.length>chunkSize||t.done+bytes.length>t.size||t.writer==null)throw StateError('Unexpected file chunk.');
      t.hash=digestChunk(t.hash,bytes);await t.writer!.writeFrom(bytes);
      if(!_live(ep)||t.canceled||!identical(t,transfer))return;
      t.done+=bytes.length;detail='Receiving '+t.name;if(t.done==t.size)_emit();else _emitProgress();
      if(t.done%windowSize==0||t.done==t.size)await _ctl({'t':'ack','id':t.id,'done':t.done});return;
    }
    final text=event.text;if(text.length>2000)throw StateError('Invalid peer message.');
    final decoded=jsonDecode(text);if(decoded is! Map)throw StateError('Invalid peer message.');final m=Map<String,dynamic>.from(decoded);
    if(m['t']=='hello'){
      final value=m['name'];
      if(m['sid']!=sid||sid==null||value is! String||value.trim().isEmpty||value.runes.length>50||RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)){
        _trace(ConnectionStage.proofRejected);_trust.invalidate(ep);_helloValidated=false;await reset(message:'Malformed peer identity. Pair again.');return;
      }
      final remote=value.trim();
      if(_helloValidated&&peer!=remote){_trace(ConnectionStage.proofRejected);_trust.invalidate(ep);_helloValidated=false;await reset(message:'Peer identity changed. Pair again.');return;}
      peer=remote;if(!_helloValidated)_trace(ConnectionStage.peerHelloValidated);_helloValidated=true;final capabilities=m['capabilities'];_peerRememberCapable=capabilities is List&&capabilities.length<=8&&capabilities.contains(rememberedCapability);detail=_trust.quickMode?'Finishing secure pairing…':'Connected to '+peer+'.';_syncTrust();_emit();await _calculateFingerprint(ep);return;
    }
    if(peer.isEmpty||!_helloValidated)throw StateError('Missing peer identity.');
    if(m['t']==rememberedCapability){
      if(!_peerRememberCapable||!_trust.quickMode||_rememberedResumeId!=null)return;
      if(!_trust.quickAuthenticated){if(m['stage']=='intent'&&_earlyRemember==null)_earlyRemember=m;return;}
      _maybeStartRemember();await _queueRememberFrame(m,ep);return;
    }
    if(m['t']=='offer'){
      if(m['id'] is! String||!RegExp(r'^[0-9a-f]{32}$').hasMatch(m['id'])||m['size'] is! int||m['size']<0||m['name'] is! String)throw StateError('Invalid offer.');
      if(_trust.quickMode&&!_trust.quickAuthenticated){await _ctl({'t':'reject','id':m['id'],'reason':'Secure pairing is finishing; retry shortly.'});return;}
      if(transfer!=null||pending!=null||_folderAction){await _ctl({'t':'reject','id':m['id'],'reason':'Receiver busy'});return;}
      if(m['size']>maximumFileSize){await _ctl({'t':'reject','id':m['id'],'reason':'File exceeds receiver limit'});return;}
      _clearCassetteCompletion();pending=IncomingOffer(m['id'],safeName(m['name']),m['size']);detail=peer+' wants to send '+pending!.name;_notify('incoming');_emit();
      if(trustedAutoSave)await accept(automatic:true);return;
    }
    final t=transfer;
    if(m['t']=='cancel'){if(t==null&&pending==null)return;if(m['id']!=null&&m['id']!=t?.id&&m['id']!=pending?.id)return;await _abort('Canceled by peer.');return;}
    if(t==null||t.canceled||m['id']!=t.id)return;
    if(m['t']=='accept'&&t.direction=='send'&&!t.accepted){t.accepted=true;detail='Sending '+t.name;_emit();unawaited(_sendFile(t,ep));}
    else if(m['t']=='reject'&&t.direction=='send'){await _abort('Declined by receiver.');}
    else if(m['t']=='ack'&&t.direction=='send'&&m['done'] is int&&m['done']>=t.acked&&m['done']<=t.size){t.done=t.acked=m['done'];if(t.done==t.size)_emit();else _emitProgress();}
    else if(m['t']=='end'&&t.direction=='recv'){
      if(t.done!=t.size||m['hash']!=hex(t.hash)){await _ctl({'t':'cancel','id':t.id});throw StateError('Integrity verification failed; file not saved.');}
      detail='Integrity verified. Saving '+t.name+'…';_emit();await _saveIncoming(t,ep);
    }else if(m['t']=='complete'&&t.direction=='send'){if(m['hash']!=hex(t.hash))throw StateError('Peer reported wrong integrity.');t.done=t.size;await _finish(t,'Sent and verified: '+t.name);}
  }
  @override void dispose(){_disposed=true;_rememberRetryTimer?.cancel();_rememberRetryTimer=null;_clearCassetteCompletion();_resumeTimer?.cancel();_resumeTimer=null;_abortRemember();_remembered?.erase();_remembered=null;unawaited(_rememberReconnect.stop());_pendingPaint?.cancel();_pendingPaint=null;_paintClock.stop();unawaited(reset(message:''));super.dispose();}
}

