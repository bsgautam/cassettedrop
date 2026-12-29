// CassetteDrop native-only ephemeral LAN pairing. No HTTP, cloud, file bytes or logs.
// Callers supply an explicitly selected active Wi-Fi/Ethernet IPv4; /24 is conservative.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart' as crypt;

const lanQrPrefix = 'CDLAN1.';
const _ttl = Duration(seconds:120);
const _handshakeTimeout = Duration(seconds:4);
const _signalTimeout = Duration(seconds:30);
const _maxSignal=150000, _maxFrame=_maxSignal+16;
const _firstPort=49152, _lastPort=65535, _maxAttempts=6;
final _rng=Random.secure();
final _magic=ascii.encode('CDL1');
final _aead=crypt.Chacha20.poly1305Aead();

enum LanFailureKind { protocol, transport, expired }
enum LanPairDiagnostic { hostListenerFailed, hostExpired, hostAttemptLimit, hostPreAnswerTransport, hostRejectedAnswer, hostApplyFailed, hostAckFailed, hostAnswerValidated, hostAnswerApplied, hostAckSent, clientTransportConnected, clientChallengeAuthenticated, clientOfferValidated, clientAnswerValidated, clientAnswerSending, clientAnswerSent, clientAckReceived }
class LanPairingException implements Exception {
  final String message;
  final LanFailureKind kind;
  const LanPairingException(this.message,{this.kind=LanFailureKind.protocol});
  @override String toString()=>message;
}
class LanPairingInvite {
  final String host;
  final int port;
  final DateTime expiresAt;
  const LanPairingInvite._(this.host,this.port,this.expiresAt);
  @override String toString()=> 'CassetteDrop LAN invite';
}
Uint8List _random(int n)=>Uint8List.fromList(List.generate(n,(_)=>_rng.nextInt(256)));
Uint8List _concat(List<List<int>> parts){
  final b=BytesBuilder(copy:true);
  for(final p in parts){b.add(p);}
  return b.takeBytes();
}
String _b64(List<int> b)=>base64Url.encode(b).replaceAll('=','');
bool _equal(List<int> a,List<int> b){
  if(a.length!=b.length)return false;
  var acc=0;for(var i=0;i<a.length;i++){acc|=a[i]^b[i];}return acc==0;
}
Uint8List _privateIp(String ip){
  final parts=ip.split('.');
  if(parts.length!=4)throw const LanPairingException('Choose a private Wi-Fi IPv4 address.');
  final octets=<int>[];
  for(final part in parts){
    if(part.isEmpty||part.length>3||!RegExp(r'^[0-9]+$').hasMatch(part))throw const LanPairingException('Invalid private IPv4 address.');
    final n=int.parse(part);
    if(n>255||n.toString()!=part)throw const LanPairingException('Invalid private IPv4 address.');
    octets.add(n);
  }
  final private=octets[0]==10||(octets[0]==172&&octets[1]>=16&&octets[1]<=31)||(octets[0]==192&&octets[1]==168);
  if(!private||octets[3]==0||octets[3]==255)throw const LanPairingException('Only private Wi-Fi IPv4 hosts are allowed.');
  return Uint8List.fromList(octets);
}
bool _same(List<int>a,List<int>b)=>a[0]==b[0]&&a[1]==b[1]&&a[2]==b[2];
void _requirePeer(String local,String remote){
  final a=_privateIp(local),b=_privateIp(remote);
  if(!_same(a,b)||_equal(a,b))throw const LanPairingException('Choose a different device on the same /24 Wi-Fi subnet.');
}
void _requirePort(int p){if(p<_firstPort||p>_lastPort)throw const LanPairingException('Invalid LAN pairing port.');}
int _now()=>DateTime.now().millisecondsSinceEpoch~/1000;
class _WireToken{
  final String host;final int port;
  final Uint8List sid,key;final int expirySeconds;
  _WireToken(this.host,this.port,this.sid,this.key,this.expirySeconds);
  DateTime get expiresAt=>DateTime.fromMillisecondsSinceEpoch(expirySeconds*1000,isUtc:true);
  Uint8List get context{
    final b=Uint8List(30),v=ByteData.view(b.buffer);
    b.setRange(0,4,_privateIp(host));v.setUint16(4,port,Endian.big);
    b.setRange(6,22,sid);v.setUint64(22,expirySeconds,Endian.big);return b;
  }
  String encode(){
    final c=context,b=Uint8List(62);
    b.setRange(0,22,c);b.setRange(22,54,key);b.setRange(54,62,c.sublist(22));
    final encoded=lanQrPrefix+_b64(b);b.fillRange(0,b.length,0);return encoded;
  }
  void clear()=>key.fillRange(0,key.length,0);
  void checkFresh([int? now]){
    final t=now??_now();
    if(expirySeconds<=t||expirySeconds>t+_ttl.inSeconds+5)throw const LanPairingException('LAN invitation expired or has an invalid time.',kind:LanFailureKind.expired);
  }
  static _WireToken parse(String code,{int? now}){
    if(code.length!=90||!code.startsWith(lanQrPrefix)||!RegExp(r'^[A-Za-z0-9_-]{83}$').hasMatch(code.substring(lanQrPrefix.length)))throw const LanPairingException('Invalid LAN pairing QR.');
    final value=code.substring(lanQrPrefix.length);
    late Uint8List bytes;
    try{bytes=base64Url.decode(base64Url.normalize(value));}catch(_){throw const LanPairingException('Invalid LAN pairing QR.');}
    if(bytes.length!=62||_b64(bytes)!=value)throw const LanPairingException('Invalid LAN pairing QR.');
    final d=ByteData.sublistView(bytes),host=bytes.sublist(0,4).join('.'),port=d.getUint16(4,Endian.big);
    final expiry=d.getUint64(54,Endian.big);
    final key=Uint8List.fromList(bytes.sublist(22,54)),sid=Uint8List.fromList(bytes.sublist(6,22));
    bytes.fillRange(0,bytes.length,0);
    final parsed=_WireToken(host,port,sid,key,expiry);
    try{
      _privateIp(host);_requirePort(port);parsed.checkFresh(now);
      if(key.every((b)=>b==0)||sid.every((b)=>b==0))throw const LanPairingException('Invalid LAN invitation.');
      return parsed;
    }catch(_){parsed.clear();rethrow;}
  }
}
// Only exact v1 PairCode JSON: data channel, host ICE routes on selected /24.
// No raw file data, arbitrary JSON, external addresses or relay/srflx candidates.
String _validateSignal(String value,String expectedType,String localIpv4,{String? expectedSid,String? expectedIp}){
  if(value.length>_maxSignal)throw const LanPairingException('LAN signaling message too large.');
  final bytes=utf8.encode(value);
  if(bytes.isEmpty||bytes.length>_maxSignal)throw const LanPairingException('LAN signaling message too large or empty.');
  dynamic j;try{j=jsonDecode(value);}catch(_){throw const LanPairingException('Invalid LAN signaling message.');}
  if(j is! Map||j.length!=4||j['v']!=1||j['type']!=expectedType||j['sid'] is! String||
      !RegExp(r'^[0-9a-f]{32}$').hasMatch(j['sid'] as String)||(expectedSid!=null&&expectedSid!=j['sid'])||j['sdp'] is! Map){
    throw const LanPairingException('Invalid or mismatched LAN signaling message.');
  }
  final desc=j['sdp'] as Map;
  if(desc.length!=2||desc['type']!=expectedType||desc['sdp'] is! String)throw const LanPairingException('Invalid LAN session description.');
  final sdp=desc['sdp'] as String;
  if(!sdp.startsWith('v=0\n')&&!sdp.startsWith('v=0\r\n'))throw const LanPairingException('Invalid LAN session description.');
  final subnet=_privateIp(localIpv4);var candidates=0,media=0;
  for(final raw in sdp.split('\n')){
    final line=raw.trim();
    if(line.contains('\u0000')||line.startsWith('a=remote-candidates:'))throw const LanPairingException('Unsupported LAN session description.');
    if(line.startsWith('m=')){
      media++;final f=line.split(RegExp(r'\s+'));
      if(f.length!=4||f[0]!='m=application'||!['UDP/DTLS/SCTP','TCP/DTLS/SCTP'].contains(f[2])||f[3]!='webrtc-datachannel')throw const LanPairingException('Only data-channel pairing is allowed.');
    }
    if(line.startsWith('c=IN ')){
      final f=line.split(RegExp(r'\s+'));
      if(f.length!=3||!['IP4','IP6'].contains(f[1]))throw const LanPairingException('Invalid LAN connection address.');
      if((f[1]=='IP4'&&f[2]=='0.0.0.0')||(f[1]=='IP6'&&f[2]=='::'))continue;
      if(f[1]!='IP4'||!_same(subnet,_privateIp(f[2]))||(expectedIp!=null&&f[2]!=expectedIp))throw const LanPairingException('LAN connection address is outside this subnet.');
    }
    if(line.startsWith('a=candidate:')){
      final f=line.split(RegExp(r'\s+'));
      if(f.length<8||f[6]!='typ'||f[7]!='host'||!['udp','tcp'].contains(f[2].toLowerCase()))throw const LanPairingException('LAN mode accepts only local host ICE candidates.');
      final address=_privateIp(f[4]),port=int.tryParse(f[5]);
      if(!_same(subnet,address)||(expectedIp!=null&&f[4]!=expectedIp)||port==null||port<1||port>65535)throw const LanPairingException('ICE candidate is outside this subnet.');
      if(f.skip(8).any((x)=>x=='raddr'||x=='rport'))throw const LanPairingException('Unexpected related ICE candidate.');
      candidates++;
    }
  }
  if(candidates<1||media!=1)throw const LanPairingException('No eligible local data-channel route. Check the selected Wi-Fi adapter and retry Quick Pair.');
  return j['sid'] as String;
}
Uint8List _proof(_WireToken t,String role,List<int> a,[List<int>? b])=>Uint8List.fromList(
  hashes.Hmac(hashes.sha256,t.key).convert(_concat([ascii.encode('CDLAN1 proof $role'),t.context,a,if(b!=null)b])).bytes);
Uint8List _u32(int n){final b=Uint8List(4);ByteData.sublistView(b).setUint32(0,n,Endian.big);return b;}
Uint8List _nonce(int sequence){final n=Uint8List(12);ByteData.sublistView(n).setUint32(8,sequence,Endian.big);return n;}
class _Channel{
  final Socket socket;final StreamIterator<Uint8List> _iter;
  Uint8List _pending=Uint8List(0);int _offset=0;bool _closed=false;
  _Channel(this.socket):_iter=StreamIterator<Uint8List>(socket);
  Future<Uint8List> read(int count,Duration timeout)async{
    if(count<0||count>_maxFrame+128)throw const LanPairingException('Invalid LAN frame length.');
    final data=Uint8List(count),clock=Stopwatch()..start();var written=0;
    while(written<count){
      if(_closed)throw const LanPairingException('LAN connection closed.',kind:LanFailureKind.transport);
      if(_offset==_pending.length){
        final remaining=timeout-clock.elapsed;
        if(remaining<=Duration.zero||!await _iter.moveNext().timeout(remaining))throw const LanPairingException('LAN pairing connection closed or timed out.',kind:LanFailureKind.transport);
        _pending=_iter.current;_offset=0;
        if(_pending.length>_maxFrame+128)throw const LanPairingException('Oversized LAN input.');
      }
      final take=min(count-written,_pending.length-_offset);
      data.setRange(written,written+take,_pending,_offset);_offset+=take;written+=take;
    }
    return data;
  }
  Future<void> write(List<int> bytes,Duration timeout)async{
    if(_closed)throw const LanPairingException('LAN connection closed.',kind:LanFailureKind.transport);
    socket.add(bytes);await socket.flush().timeout(timeout);
  }
  Future<void> close({bool graceful=false})async{
    if(_closed)return;_closed=true;
    if(graceful){try{await socket.close().timeout(const Duration(seconds:1));}catch(_){}}
    socket.destroy();try{await _iter.cancel();}catch(_){}
  }
}
class _SecureChannel{
  final _Channel channel;final _WireToken token;
  final Uint8List serverNonce,clientNonce;
  final crypt.SecretKey hostToClient,clientToHost;
  _SecureChannel(this.channel,this.token,this.serverNonce,this.clientNonce,this.hostToClient,this.clientToHost);
  static Future<_SecureChannel> derive(_Channel c,_WireToken t,Uint8List sn,Uint8List cn)async{
    final hkdf=crypt.Hkdf(hmac:crypt.Hmac.sha256(),outputLength:32),salt=_concat([sn,cn]);
    Future<crypt.SecretKey> key(String label)=>hkdf.deriveKey(secretKey:crypt.SecretKey(t.key),nonce:salt,info:_concat([ascii.encode('CDLAN1 directional key $label'),t.context]));
    return _SecureChannel(c,t,sn,cn,await key('H2C'),await key('C2H'));
  }
  Uint8List aad(bool h2c,int sequence,int kind,int length)=>_concat([ascii.encode('CDLAN1 encrypted frame'),token.context,serverNonce,clientNonce,[h2c?1:2,kind],_u32(sequence),_u32(length)]);
  Future<void> send(String text,{required bool h2c,required int sequence,required int kind})async{
    token.checkFresh();final plain=utf8.encode(text),length=plain.length+16;
    if(plain.isEmpty||length>_maxFrame)throw const LanPairingException('Invalid LAN signaling frame length.');
    final box=await _aead.encrypt(plain,secretKey:h2c?hostToClient:clientToHost,nonce:_nonce(sequence),aad:aad(h2c,sequence,kind,length));
    await channel.write(_concat([_u32(length),box.cipherText,box.mac.bytes]),_signalTimeout);
  }
  Future<String> receive({required bool h2c,required int sequence,required int kind})async{
    token.checkFresh();final clock=Stopwatch()..start(),header=await channel.read(4,_signalTimeout);
    final length=ByteData.sublistView(header).getUint32(0,Endian.big);
    if(length<=16||length>_maxFrame)throw const LanPairingException('Invalid or oversized LAN frame.');
    final remaining=_signalTimeout-clock.elapsed;if(remaining<=Duration.zero)throw const LanPairingException('LAN pairing timed out.',kind:LanFailureKind.transport);
    final body=await channel.read(length,remaining),box=crypt.SecretBox(body.sublist(0,length-16),nonce:_nonce(sequence),mac:crypt.Mac(body.sublist(length-16)));
    try{
      final data=await _aead.decrypt(box,secretKey:h2c?hostToClient:clientToHost,aad:aad(h2c,sequence,kind,length));token.checkFresh();return utf8.decode(data);
    }on LanPairingException{rethrow;}catch(_){throw const LanPairingException('LAN message authentication failed.');}
  }
}
typedef _PeerCheck=String? Function(Socket);
typedef _Connector=Future<Socket> Function();

class LanPairingHost{
  final ServerSocket _server;final _WireToken _wire;
  final String _offer,_offerSid;
  final FutureOr<void> Function(String) _onAnswer;
  final void Function(String)? _onError;final _PeerCheck _peerCheck;final void Function(LanPairDiagnostic)? _diagnostic;
  final Completer<void> _done=Completer<void>();
  final Set<_Channel> _channels={};
  StreamSubscription<Socket>? _subscription;Timer? _timer;
  bool _closed=false,_claimed=false,_completedSuccessfully=false;int _attempts=0;
  LanPairingHost._(this._server,this._wire,this._offer,this._offerSid,this._onAnswer,this._onError,this._peerCheck,this._diagnostic);
  String get localIpv4=>_wire.host;
  int get port=>_wire.port;
  DateTime get expiresAt=>_wire.expiresAt;
  bool get isClosed=>_closed;
  bool get isClaimed=>_claimed;
  /// True only after the authenticated answer was applied and the ACK sent.
  bool get completedSuccessfully=>_completedSuccessfully;
  Future<void> get done=>_done.future;
  String get token{
    if(_closed||_claimed)throw const LanPairingException('LAN invitation is no longer active.');
    _wire.checkFresh();return _wire.encode();
  }
  /// Caller supplies explicitly selected verified Wi-Fi/Ethernet IPv4, never a wildcard.
  static Future<LanPairingHost> start({required String localIpv4,required String offer,
    required FutureOr<void> Function(String answer) onAnswer,void Function(String message)? onError,void Function(LanPairDiagnostic)? diagnostic})async{
    _privateIp(localIpv4);final sid=_validateSignal(offer,'offer',localIpv4,expectedIp:localIpv4);
    ServerSocket? server;
    for(var i=0;i<6&&server==null;i++){
      try{server=await ServerSocket.bind(InternetAddress(localIpv4),_firstPort+_rng.nextInt(_lastPort-_firstPort+1),backlog:2,shared:false);}
      on SocketException{}
    }
    if(server==null)throw const LanPairingException('Could not listen on the selected LAN adapter.',kind:LanFailureKind.transport);
    return _startBound(server,localIpv4,server.port,offer,sid,onAnswer,onError,(socket){
      try{_requirePeer(localIpv4,socket.remoteAddress.address);return socket.address.address==localIpv4?socket.remoteAddress.address:null;}catch(_){return null;}
    },diagnostic:diagnostic);
  }
  // Transport injection is private. Tests generate a separate test-only library copy.
  static LanPairingHost _startBound(ServerSocket server,String ip,int port,String offer,String sid,
      FutureOr<void> Function(String) onAnswer,void Function(String)? onError,_PeerCheck peerCheck,{void Function(LanPairDiagnostic)? diagnostic}){
    final wire=_WireToken(ip,port,_random(16),_random(32),_now()+_ttl.inSeconds);
    final h=LanPairingHost._(server,wire,offer,sid,onAnswer,onError,peerCheck,diagnostic);
    h._timer=Timer(_ttl,(){h._report('LAN invitation expired. Generate a fresh QR.',LanPairDiagnostic.hostExpired);unawaited(h.close());});
    h._subscription=server.listen((s)=>h._accept(s),onError:(_){h._report('LAN listener failed. Retry Quick Pair.',LanPairDiagnostic.hostListenerFailed);unawaited(h.close());});
    return h;
  }
  void _note(LanPairDiagnostic stage){try{_diagnostic?.call(stage);}catch(_){}}
  void _report(String m,LanPairDiagnostic stage){_note(stage);try{_onError?.call(m);}catch(_){}}
  void _accept(Socket s){
    if(_closed||_claimed){s.destroy();return;}
    _attempts++;
    if(_attempts>_maxAttempts||_channels.length>=2){s.destroy();if(_attempts>_maxAttempts){_report('Too many LAN pairing attempts. Generate a new QR.',LanPairDiagnostic.hostAttemptLimit);unawaited(close());}return;}
    final peerIp=_peerCheck(s);
    if(peerIp==null){s.destroy();return;}
    final c=_Channel(s);_channels.add(c);unawaited(_handle(c,peerIp));
  }
  Future<void> _handle(_Channel c,String peerIp)async{
    var won=false,success=false;var phase='authenticate';
    try{
      _wire.checkFresh();final sn=_random(16);
      await c.write(_concat([_magic,_wire.sid,sn,_proof(_wire,'server',sn)]),_handshakeTimeout);
      final response=await c.read(48,_handshakeTimeout),cn=response.sublist(0,16);
      if(!_equal(response.sublist(16),_proof(_wire,'client',sn,cn)))throw const LanPairingException('Invalid LAN authentication.');
      _wire.checkFresh();
      if(_closed||_claimed)throw const LanPairingException('LAN invite already used.');
      _claimed=true;won=true;await _server.close();
      for(final other in _channels.toList()){if(!identical(other,c))unawaited(other.close());}
      final secure=await _SecureChannel.derive(c,_wire,sn,cn);phase='awaitAnswer';
      await secure.send(_offer,h2c:true,sequence:1,kind:1);
      final answer=await secure.receive(h2c:false,sequence:1,kind:2);phase='validateAnswer';
      _validateSignal(answer,'answer',localIpv4,expectedSid:_offerSid,expectedIp:peerIp);_wire.checkFresh();_note(LanPairDiagnostic.hostAnswerValidated);
      if(_closed)throw const LanPairingException('LAN pairing canceled.');
      phase='applyAnswer';await Future<void>.sync(()=>_onAnswer(answer)).timeout(_signalTimeout);_wire.checkFresh();_note(LanPairDiagnostic.hostAnswerApplied);
      if(_closed)throw const LanPairingException('LAN pairing canceled.');
      phase='ack';await secure.send('ok',h2c:true,sequence:2,kind:3);success=true;_completedSuccessfully=true;_note(LanPairDiagnostic.hostAckSent);
    }catch(error){if(won&&!_closed){final transport=error is SocketException||error is TimeoutException||(error is LanPairingException&&error.kind==LanFailureKind.transport);final diagnostic=phase=='awaitAnswer'&&transport?LanPairDiagnostic.hostPreAnswerTransport:phase=='applyAnswer'?LanPairDiagnostic.hostApplyFailed:phase=='ack'?LanPairDiagnostic.hostAckFailed:LanPairDiagnostic.hostRejectedAnswer;_report('LAN pairing did not complete. Create a fresh Quick Pair QR.',diagnostic);}}
    finally{_channels.remove(c);await c.close(graceful:success);if(won)await close();}
  }
  Future<void> close()async{
    if(_closed)return done;
    _closed=true;_timer?.cancel();_wire.clear();
    for(final c in _channels.toList()){unawaited(c.close());}_channels.clear();
    try{await _subscription?.cancel();}catch(_){}
    try{await _server.close();}catch(_){}
    if(!_done.isCompleted)_done.complete();
  }
}
class LanPairingClient{
  static LanPairingInvite inspect(String token){
    final w=_WireToken.parse(token);try{return LanPairingInvite._(w.host,w.port,w.expiresAt);}finally{w.clear();}
  }
  static Future<void> exchange(String token,Future<String> Function(String offer) createAnswer,
      {required String localIpv4,required bool confirmed,void Function(LanPairDiagnostic)? diagnostic})async{
    if(!confirmed)throw const LanPairingException('Confirm this LAN invitation first.');
    final w=_WireToken.parse(token);
    try{_requirePeer(localIpv4,w.host);
      await _exchangeVia(w,localIpv4,createAnswer,()=>Socket.connect(InternetAddress(w.host),w.port,sourceAddress:InternetAddress(localIpv4),timeout:_handshakeTimeout),diagnostic:diagnostic);
    }finally{w.clear();}
  }
  static Future<void> _exchangeVia(_WireToken w,String localIpv4,Future<String> Function(String) answer,_Connector connector,{void Function(LanPairDiagnostic)? diagnostic})async{
    _requirePeer(localIpv4,w.host);w.checkFresh();_Channel? c;var stage='contact';
    void note(LanPairDiagnostic phase){try{diagnostic?.call(phase);}catch(_){}}
    String stageFailure()=>switch(stage){'contact'=>'Windows invitation is unreachable or no longer active. Keep both apps open on the same Wi-Fi and create a fresh QR.','authenticate'=>'Could not authenticate the current invitation. Create a fresh Quick Pair QR.','offer'=>'Secure invitation could not be read. Create a fresh QR.','route'=>'Could not establish a local file-transfer route. Check the selected Wi-Fi network and retry Quick Pair.','answer'||'ack'=>'Windows did not confirm secure pairing. Create a fresh QR and retry.',_=>'Quick Pair did not complete. Retry with a fresh QR.'};
    try{
      c=_Channel(await connector().timeout(_handshakeTimeout));stage='authenticate';note(LanPairDiagnostic.clientTransportConnected);
      final hello=await c.read(68,_handshakeTimeout),sn=hello.sublist(20,36);
      if(!_equal(hello.sublist(0,4),_magic)||!_equal(hello.sublist(4,20),w.sid)||!_equal(hello.sublist(36),_proof(w,'server',sn)))throw const LanPairingException('The LAN device could not be authenticated.');
      w.checkFresh();note(LanPairDiagnostic.clientChallengeAuthenticated);final cn=_random(16);
      await c.write(_concat([cn,_proof(w,'client',sn,cn)]),_handshakeTimeout);
      final secure=await _SecureChannel.derive(c,w,sn,cn);stage='offer';
      final offer=await secure.receive(h2c:true,sequence:1,kind:1),sid=_validateSignal(offer,'offer',localIpv4,expectedIp:w.host);note(LanPairDiagnostic.clientOfferValidated);
      w.checkFresh();stage='route';final response=await answer(offer).timeout(_signalTimeout);
      _validateSignal(response,'answer',localIpv4,expectedSid:sid,expectedIp:localIpv4);note(LanPairDiagnostic.clientAnswerValidated);
      stage='answer';note(LanPairDiagnostic.clientAnswerSending);await secure.send(response,h2c:false,sequence:1,kind:2);note(LanPairDiagnostic.clientAnswerSent);stage='ack';
      if(await secure.receive(h2c:true,sequence:2,kind:3)!='ok')throw const LanPairingException('LAN pairing acknowledgment failed.');note(LanPairDiagnostic.clientAckReceived);
    }on LanPairingException catch(error){if(error.kind==LanFailureKind.transport)throw LanPairingException(stageFailure(),kind:error.kind);rethrow;}
    catch(error){throw LanPairingException(stageFailure(),kind:error is SocketException||error is TimeoutException?LanFailureKind.transport:LanFailureKind.protocol);}
    finally{await c?.close();}
  }
}
