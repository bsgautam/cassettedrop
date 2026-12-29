// Native foreground remembered-peer discovery. Wire never carries persistent IDs or names.
// No file data, no cloud, no automatic file acceptance. Caller must select active private LAN.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart' as crypt;
import 'lan_pairing.dart';

const rememberedDiscoveryPort = 43872;
const _deadline = Duration(seconds: 8);
const _queryInterval = Duration(milliseconds: 2500);
const _maxQueryAttempts = 4; // matches the host's four queries per peer per 10s
const _authenticatedDeadline = Duration(seconds:25);
const _leaseDeadline = Duration(seconds:23);
const _challengeLife = Duration(seconds: 4);
const _maxPacket = 512, _maxPeers = 16, _maxPending = 16;
final _rng = Random.secure();
final _aead = crypt.Chacha20.poly1305Aead();
class RememberedDiscoveryException implements Exception {
  final String message;
  const RememberedDiscoveryException(this.message);
  @override String toString() => message;
}
const _failed = RememberedDiscoveryException('Remembered device unavailable. Use QR pairing.');
String _random() => _b64(List.generate(32, (_) => _rng.nextInt(256)));
String _b64(List<int> x) => base64Url.encode(x).replaceAll('=', '');
List<int> _decode(String x) => base64Url.decode(base64Url.normalize(x));
bool _valid64(String x, int n) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(x)) return false;
  try { final b = _decode(x); return b.length == n && _b64(b) == x; } catch (_) { return false; }
}
bool _equal(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var v=0; for (var i=0;i<a.length;i++) { v |= a[i]^b[i]; } return v==0;
}
String _mac(List<int> root, String label, List<String> values) =>
    _b64(hashes.Hmac(hashes.sha256, root).convert(utf8.encode(['CDREM1',label,...values].join('|'))).bytes);
bool _check(List<int> root,String label,List<String> values,String tag) =>
    _valid64(tag,32) && _equal(_decode(_mac(root,label,values)),_decode(tag));
List<int> _ip(String x, {bool fixture=false}) {
  final p=x.split('.');
  if(p.length!=4 || p.any((s)=>!RegExp(r'^(0|[1-9][0-9]{0,2})$').hasMatch(s))) throw _failed;
  final a=p.map(int.parse).toList();
  if(a.any((i)=>i>255)||a.last==0||a.last==255) throw _failed;
  if (!(a.first==10 || (a.first==172 && a[1]>=16 && a[1]<=31) || (a.first==192&&a[1]==168) || (fixture&&a.first==127&&a[1]==0&&a[2]==0))) throw _failed;
  return a;
}
bool _neighbor(String local,String remote,{bool fixture=false}) {
  try { final a=_ip(local,fixture:fixture),b=_ip(remote,fixture:fixture);
    return local!=remote && a[0]==b[0]&&a[1]==b[1]&&a[2]==b[2];
  } catch (_) {return false;}
}
List<String>? _parse(Datagram d) {
  if(d.data.isEmpty||d.data.length>_maxPacket)return null;
  try {
    final a=ascii.decode(d.data).split('|');
    if(a.length<3||a[0]!='CDREM1')return null;
    return a;
  }catch(_){return null;}
}
void _send(RawDatagramSocket s,List<String> fields,String ip,int port) {
  final bytes=ascii.encode(['CDREM1',...fields].join('|'));
  if(bytes.length>_maxPacket)throw _failed;
  if(s.send(bytes,InternetAddress(ip),port)!=bytes.length)throw _failed;
}
Future<crypt.SecretKey> _key(List<int> root,List<String> transcript) async =>
  crypt.Hkdf(hmac:crypt.Hmac.sha256(),outputLength:32).deriveKey(
    secretKey:crypt.SecretKey(root),nonce:_decode(transcript[0]),info:utf8.encode(['CDREM1','token-key',...transcript].join('|')));
List<int> _aad(List<String> transcript)=>utf8.encode(['CDREM1','token',...transcript].join('|'));
class RememberedLease {
  final String token;
  final FutureOr<void> Function() cancel;
  // Only the controller knows whether its exact LAN host is still unclaimed.
  // Default false prevents a new query from interrupting an active handshake.
  final bool Function()? canReplace;
  const RememberedLease(this.token,this.cancel,{this.canReplace});
  @override String toString()=>'Remembered pairing lease';
}
class _Pending {
  final String peerId;
  final List<String> transcript;
  final int until;
  _Pending(this.peerId,this.transcript,this.until);
}
class _Rate {
  int count=0;
  int start=0;
}
class RememberedDiscoveryHost {
  final String localIpv4;
  final Map<String,Uint8List> _roots;
  final Future<RememberedLease> Function(String peerId,String remoteIpv4) _create;
  final bool _fixture;
  final RawDatagramSocket _socket;
  final _clock=Stopwatch()..start();
  final _pending=<String,_Pending>{};
  final _active=<String,_Pending>{};
  final _releasing=<String,Future<void>>{};
  Future<void>? _closing;
  final _seen=<String,int>{};
  final _sourceRate=<String,_Rate>{};
  final _peerRate=<String,_Rate>{};
  final _globalRate=_Rate();
  final _leases=<String,RememberedLease>{};
  final _leaseTimers=<String,Timer>{};
  final _busy=<String>{};
  bool _closed=false;
  late StreamSubscription<RawSocketEvent> _subscription;
  late Timer _cleanup;
  RememberedDiscoveryHost._(this.localIpv4,this._roots,this._create,this._fixture,this._socket);
  static Future<RememberedDiscoveryHost> start({required String localIpv4,required Map<String,List<int>> roots,required Future<RememberedLease> Function(String peerId,String remoteIpv4) createLease}) =>
      _start(localIpv4,roots,createLease,false);
  static Future<RememberedDiscoveryHost> _start(String ip, Map<String,List<int>> roots, Future<RememberedLease> Function(String,String) create,bool fixture) async {
    _ip(ip,fixture:fixture);
    if(roots.isEmpty||roots.length>_maxPeers||roots.keys.any((s)=>s.isEmpty||s.length>128)||roots.values.any((v)=>v.length!=32||v.any((i)=>i<0||i>255)))throw _failed;
    final copied=<String,Uint8List>{};
    for(final e in roots.entries){if(copied.values.any((r)=>_equal(r,e.value)))throw _failed;copied[e.key]=Uint8List.fromList(e.value);}
    // Windows receives directed broadcasts reliably through wildcard bind. Every packet is scoped
    // to selected /24 and the authenticated transcript verifies the selected IP at both ends.
    final sock=await RawDatagramSocket.bind(fixture?InternetAddress(ip):InternetAddress.anyIPv4,rememberedDiscoveryPort,reuseAddress:false,reusePort:false);
    final h=RememberedDiscoveryHost._(ip,copied,create,fixture,sock);
    h._subscription=sock.listen((event){if(event==RawSocketEvent.read){Datagram? d; while((d=sock.receive())!=null){unawaited(h._receive(d!));}}},onError:(_){unawaited(h.close());});
    h._cleanup=Timer.periodic(const Duration(seconds:1),(_)=>h._prune());
    return h;
  }
  bool _allow(_Rate r,int limit,int now){
    if(now-r.start>=10000){r.start=now;r.count=0;}
    return ++r.count<=limit;
  }
  void _prune(){
    final now=_clock.elapsedMilliseconds;
    _pending.removeWhere((_,p)=>p.until<now);
    _seen.removeWhere((_,until)=>until<now);
    _sourceRate.removeWhere((_,r)=>now-r.start>=10000);
    _peerRate.removeWhere((_,r)=>now-r.start>=10000);
  }
  bool _replaceable(RememberedLease? lease){
    if(lease==null)return true;
    try{return lease.canReplace?.call()==true;}catch(_){return false;}
  }
  Future<void> _receive(Datagram d) async {
    if(_closed)return;
    final ip=d.address.address;
    if(!_neighbor(localIpv4,ip,fixture:_fixture)||d.port<1024)return;
    final a=_parse(d);if(a==null)return;
    final now=_clock.elapsedMilliseconds;
    if(!_allow(_globalRate,80,now))return;
    if(!_sourceRate.containsKey(ip)&&_sourceRate.length>=64)return;
    if(!_allow(_sourceRate.putIfAbsent(ip,()=>_Rate()),20,now))return;
    try {
      if(a[1]=='q'&&a.length==4&&_valid64(a[2],32)&&_valid64(a[3],32)){
        if(_pending.length>=_maxPending||_seen.length>=128)return;
        final n=a[2], source=[n,ip,'${d.port}'];
        String? id;
        for(final e in _roots.entries){if(_check(e.value,'query',source,a[3]))id=e.key;}
        if(id==null||_busy.contains(id)||!_replaceable(_leases[id])||_seen.containsKey(n))return;
        if(!_allow(_peerRate.putIfAbsent(id,()=>_Rate()),4,now))return;
        _seen[n]=now+30000;
        final m=_random(),t=[n,m,ip,'${d.port}',localIpv4,'$rememberedDiscoveryPort'];
        _pending[n]=_Pending(id,t,now+_challengeLife.inMilliseconds);
        _send(_socket,['c',n,m,_mac(_roots[id]!,'challenge',t)],ip,d.port);
      } else if(a[1]=='p'&&a.length==5&&_valid64(a[2],32)&&_valid64(a[3],32)&&_valid64(a[4],32)){
        final p=_pending[a[2]];
        if(p==null||p.until<now||p.transcript[1]!=a[3]||p.transcript[2]!=ip||p.transcript[3]!='${d.port}')return;
        final root=_roots[p.peerId];
        final prior=_leases[p.peerId];
        if(root==null||_busy.contains(p.peerId)||!_replaceable(prior)||!_check(root,'proof',p.transcript,a[4]))return;
        _pending.remove(a[2]);_busy.add(p.peerId);_active[p.peerId]=p;
        final leaseUntil=now+_leaseDeadline.inMilliseconds;
        RememberedLease? lease;
        try {
          // Fresh authenticated proof may replace only a controller-confirmed unclaimed lease.
          // The busy marker remains through old asynchronous cleanup and fresh creation.
          if(prior!=null){
            _leaseTimers.remove(p.peerId)?.cancel();_leases.remove(p.peerId);
            await prior.cancel();
          }
          if(_closed||!identical(_roots[p.peerId],root)||!identical(_active[p.peerId],p)||_clock.elapsedMilliseconds>leaseUntil)return;
          // Asynchronous create is allowed only after mutual authentication. Late result is canceled.
          lease=await _create(p.peerId,ip);
          if(_closed||!identical(_roots[p.peerId],root)||!identical(_active[p.peerId],p)||_clock.elapsedMilliseconds>leaseUntil){await lease.cancel();return;}
          final inv=LanPairingClient.inspect(lease.token);
          if(!_fixture&&inv.host!=localIpv4){await lease.cancel();return;}
          final key=await _key(root,p.transcript);
          final nonce=List.generate(12,(_)=>_rng.nextInt(256));
          final box=await _aead.encrypt(utf8.encode(lease.token),secretKey:key,nonce:nonce,aad:_aad(p.transcript));
          if(_closed||!identical(_roots[p.peerId],root)||!identical(_active[p.peerId],p)||_clock.elapsedMilliseconds>leaseUntil){await lease.cancel();return;}
          _leases[p.peerId]=lease;
          _leaseTimers[p.peerId]=Timer(inv.expiresAt.difference(DateTime.now()),(){if(identical(_leases[p.peerId],lease))unawaited(release(p.peerId));});
          _send(_socket,['t',a[2],a[3],_b64(box.nonce),_b64(box.cipherText),_b64(box.mac.bytes)],ip,d.port);
        } catch(_){ if(lease!=null){_leases.remove(p.peerId);_leaseTimers.remove(p.peerId)?.cancel();try{await lease.cancel();}catch(_){}} }
        finally{if(!_leases.containsKey(p.peerId)&&identical(_active[p.peerId],p))_active.remove(p.peerId);_busy.remove(p.peerId);}
      } else if(a[1]=='x'&&a.length==5&&_valid64(a[2],32)&&_valid64(a[3],32)&&_valid64(a[4],32)){
        // Best-effort authenticated abort from the exact original client socket/transcript.
        // A replay or old abort cannot revoke a superseding lease.
        _Pending? p=_pending[a[2]];
        var active=false;
        if(p==null){for(final item in _active.values){if(item.transcript[0]==a[2]){p=item;active=true;break;}}}
        if(p==null||p.transcript[1]!=a[3]||p.transcript[2]!=ip||p.transcript[3]!='${d.port}')return;
        final root=_roots[p.peerId];
        if(root==null||!_check(root,'cancel',p.transcript,a[4]))return;
        if(active){
          // Once the TCP host is claimed, a late UDP abort must not disrupt it.
          final current=_leases[p.peerId];
          if(current==null||_replaceable(current))await release(p.peerId);
        }else{_pending.remove(a[2]);}
      }
    }catch(_){ /* invalid or unauthenticated packets never produce diagnostic detail */ }
  }
  // Caller invokes release after existing LAN session completes or expires. Does not forget trust.
  Future<void> release(String peerId) {
    _pending.removeWhere((_,p)=>p.peerId==peerId);_active.remove(peerId);
    _leaseTimers.remove(peerId)?.cancel();
    final existing=_releasing[peerId];if(existing!=null)return existing;
    final l=_leases.remove(peerId);if(l==null)return Future<void>.value();
    final ownsBusy=_busy.add(peerId),done=Completer<void>();_releasing[peerId]=done.future;
    unawaited(()async{try{await l.cancel();}catch(_){}finally{
      if(ownsBusy)_busy.remove(peerId);_releasing.remove(peerId);done.complete();
    }}());return done.future;
  }
  Future<void> revoke(String peerId) async {
    final root=_roots.remove(peerId);if(root!=null)root.fillRange(0,root.length,0);
    _pending.removeWhere((_,p)=>p.peerId==peerId);await release(peerId);
  }
  Future<void> close() {
    final prior=_closing;if(prior!=null)return prior;
    final done=Completer<void>();_closing=done.future;
    _closed=true;_cleanup.cancel();_socket.close();
    for(final r in _roots.values){r.fillRange(0,r.length,0);} _roots.clear();_pending.clear();_active.clear();_seen.clear();
    unawaited(()async{try{
      await _subscription.cancel();
      for(final id in _leases.keys.toList()){await release(id);}
      await Future.wait(_releasing.values.toList());
      // In-flight create callbacks are invalidated synchronously; a late result
      // cancels its own lease. Do not await a controller callback from close.
    }catch(_){}finally{done.complete();}}());return done.future;
  }
}
class RememberedDiscoveryClient {
  final RawDatagramSocket _socket;
  final Uint8List _root;
  final String localIpv4;
  final bool _fixture;
  bool _closed=false;
  final _result=Completer<String>();
  StreamSubscription<RawSocketEvent>? _sub;
  Timer? _timer;
  Timer? _queryTimer;
  List<String>? _transcript;
  RememberedDiscoveryClient._(this._socket,this.localIpv4,this._root,this._fixture);
  static Future<RememberedDiscoveryClient> start({required String localIpv4,required List<int> root})=>_start(localIpv4,root,false,null);
  static Future<RememberedDiscoveryClient> _start(String ip,List<int> root,bool fixture,String? target) async {
    final a=_ip(ip,fixture:fixture);
    if(root.length!=32||root.any((i)=>i<0||i>255))throw _failed;
    final s=await RawDatagramSocket.bind(InternetAddress(ip),0,reuseAddress:false,reusePort:false);
    final c=RememberedDiscoveryClient._(s,ip,Uint8List.fromList(root),fixture);
    c._listen(target??'${a[0]}.${a[1]}.${a[2]}.255');return c;
  }
  Future<String> get result=>_result.future;
  void _listen(String target){
    // A receiver may open later or the first broadcast may be lost. Fresh
    // query nonces (never replaying a nonce) preserve the host's replay cache.
    // Only the latest outstanding query is eligible; stop on authentication.
    String? q;
    var attempts=0;
    List<String>? t;
    void query(){
      if(_closed||t!=null||attempts>=_maxQueryAttempts)return;
      final nonce=_random();q=nonce;attempts++;
      final source=[nonce,localIpv4,'${_socket.port}'];
      try{_send(_socket,['q',nonce,_mac(_root,'query',source)],target,rememberedDiscoveryPort);}
      catch(_){ /* a transient pre-auth send failure uses the same bounded retry window */ }
    }
    bool decoding=false;
    _socket.broadcastEnabled=true;
    _sub=_socket.listen((event){
      if(event!=RawSocketEvent.read||_closed)return;
      Datagram? next;while((next=_socket.receive())!=null){
        final d=next!;
        final ip=d.address.address;
        if(d.port!=rememberedDiscoveryPort||!_neighbor(localIpv4,ip,fixture:_fixture))continue;
        final a=_parse(d);final current=q;if(a==null||current==null||a[2]!=current)continue;
        if(a[1]=='c'&&a.length==5&&t==null&&_valid64(a[3],32)){
          final candidate=[current,a[3],localIpv4,'${_socket.port}',ip,'$rememberedDiscoveryPort'];
          if(!_check(_root,'challenge',candidate,a[4]))continue;
          t=candidate;_transcript=candidate;_queryTimer?.cancel();
          _timer?.cancel();
          _timer=Timer(_authenticatedDeadline,()=>unawaited(cancel()));
          try{_send(_socket,['p',current,a[3],_mac(_root,'proof',candidate)],ip,d.port);}catch(_){unawaited(cancel());}
        } else if(a[1]=='t'&&a.length==7&&t!=null&&!decoding&&t![4]==ip&&t![1]==a[3]&&_valid64(a[4],12)&&_valid64(a[5],90)&&_valid64(a[6],16)){
          decoding=true;
          unawaited(() async {
            try{
              final transcript=t!;
              final key=await _key(_root,transcript);
              final plain=await _aead.decrypt(crypt.SecretBox(_decode(a[5]),nonce:_decode(a[4]),mac:crypt.Mac(_decode(a[6]))),secretKey:key,aad:_aad(transcript));
              final token=utf8.decode(plain);
              final invite=LanPairingClient.inspect(token);
              if(!_fixture&&invite.host!=ip)throw _failed;
              if(!_closed&&!_result.isCompleted){_result.complete(token);await _finish();}
            }catch(_){decoding=false;}
          }());
        }
      }
    },onError:(_){if(t!=null)unawaited(cancel());});
    _timer=Timer(_deadline,()=>unawaited(cancel()));
    query();
    _queryTimer=Timer.periodic(_queryInterval,(timer){query();if(attempts>=_maxQueryAttempts)timer.cancel();});
  }
  Future<void> _finish() async {
    if(_closed)return;_closed=true;_timer?.cancel();_queryTimer?.cancel();_socket.close();_root.fillRange(0,_root.length,0);await _sub?.cancel();
  }
  Future<void> cancel() async {
    if(!_result.isCompleted){
      final t=_transcript;
      if(!_closed&&t!=null){try{_send(_socket,['x',t[0],t[1],_mac(_root,'cancel',t)],t[4],rememberedDiscoveryPort);}catch(_){}}
      _result.completeError(_failed);
    }
    await _finish();
  }
}
