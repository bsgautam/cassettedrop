// The real module is copied into a disposable Dart library with loopback-only
// private test helpers appended. Production exports no transport injection.
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

const _fixture = r'''
const testHostIp='192.168.42.10', testClientIp='192.168.42.11', testPort=55000;
const testSid='11111111111111111111111111111111';
String signal(String type,String ip,{String sid=testSid,String? extra})=>jsonEncode({
  'v':1,'type':type,'sid':sid,'sdp':{'type':type,'sdp':
  'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n'
  'c=IN IP4 0.0.0.0\r\na=candidate:1 1 udp 2122260223 $ip 51234 typ host\r\n'+(extra??'')}
});
void yes(bool condition,String name){if(!condition)throw StateError('FAIL: $name');stdout.writeln('PASS: $name');}
Future<void> rejects(FutureOr<void> Function() fn,String name)async{
  try{await fn();}on LanPairingException{stdout.writeln('PASS: $name');return;}throw StateError('FAIL: $name (accepted)');
}
class FixtureHost{
  final LanPairingHost host;final int actualPort;final String token;
  FixtureHost(this.host,this.actualPort,this.token);
}
Future<FixtureHost> loopbackHost(FutureOr<void> Function(String) onAnswer)async{
  final s=await ServerSocket.bind(InternetAddress.loopbackIPv4,0,shared:false);
  final h=LanPairingHost._startBound(s,testHostIp,testPort,signal('offer',testHostIp),testSid,onAnswer,null,
    (socket)=>socket.remoteAddress.isLoopback?testClientIp:null);
  return FixtureHost(h,s.port,h.token);
}
Future<void> viaLoopback(String token,int actualPort,Future<String> Function(String) answer,
  {String local=testClientIp})async{
  final w=_WireToken.parse(token);
  try{await LanPairingClient._exchangeVia(w,local,answer,
      ()=>Socket.connect(InternetAddress.loopbackIPv4,actualPort,timeout:const Duration(seconds:2)));}
  finally{w.clear();}
}
String modifyToken(String token,void Function(Uint8List) change){
  final b=base64Url.decode(base64Url.normalize(token.substring(lanQrPrefix.length)));
  change(b);return lanQrPrefix+_b64(b);
}
Future<void> adversarialServer(String mode)async{
  final s=await ServerSocket.bind(InternetAddress.loopbackIPv4,0,shared:false);
  final w=_WireToken(testHostIp,testPort,_random(16),_random(32),_now()+120);
  final ended=Completer<void>();
  var exercised=false;
  final subscription=s.listen((socket) async {
    final c=_Channel(socket);
    try{
      if(mode=='silence'){
        exercised=true;
        await Future<void>.delayed(const Duration(seconds:5));
      }else if(mode=='wrongHello'){
        final sn=_random(16);
        await c.write(_concat([_magic,w.sid,sn,Uint8List(32)]),_handshakeTimeout);exercised=true;
      }else{
        final sn=_random(16);
        await c.write(_concat([_magic,w.sid,sn,_proof(w,'server',sn)]),_handshakeTimeout);
        final response=await c.read(48,_handshakeTimeout),cn=response.sublist(0,16);
        if(!_equal(response.sublist(16),_proof(w,'client',sn,cn)))throw StateError('Fixture authentication failed.');
        if(mode=='oversized'){
          await c.write(_u32(_maxFrame+1),_handshakeTimeout);exercised=true;
        }else if(mode=='tamper'){
          final secure=await _SecureChannel.derive(c,w,sn,cn);
          final p=utf8.encode(signal('offer',testHostIp)),length=p.length+16;
          final box=await _aead.encrypt(p,secretKey:secure.hostToClient,
            nonce:_nonce(1),aad:secure.aad(true,1,1,length));
          final changed=Uint8List.fromList(box.mac.bytes);changed[0]^=1;
          await c.write(_concat([_u32(length),box.cipherText,changed]),_handshakeTimeout);exercised=true;
        }else if(mode=='truncated'){
          await c.write(_concat([_u32(250),[1,2,3]]),_handshakeTimeout);exercised=true;
        }
      }
    }catch(_){/* transport close by rejecting client is expected */}
    finally{await c.close(graceful:true);if(!ended.isCompleted)ended.complete();}
  });
  var called=false;
  try{
    await rejects(()=>viaLoopback(w.encode(),s.port,(offer)async{called=true;return signal('answer',testClientIp);}),mode+' is rejected');
    yes(!called,mode+' never invokes answer callback');
    await ended.future.timeout(const Duration(seconds:8));
    yes(exercised,mode+' fixture actually exercised its intended adversarial path');
  }finally{w.clear();await subscription.cancel();await s.close();}
}
Future<void> main()async{
  var accepted=0,clientCalls=0;String? received;
  final fixture=await loopbackHost((text){accepted++;received=text;});
  final token=fixture.token;
  try{
    final inspected=LanPairingClient.inspect(token);
    yes(token.length==90&&token.startsWith(lanQrPrefix)&&inspected.host==testHostIp&&inspected.port==testPort,
        'compact canonical 90-character QR');
    await rejects(()=>LanPairingClient.exchange(token,(_)async{clientCalls++;return '';},
      localIpv4:testClientIp,confirmed:false),'explicit consent required before socket');
    await rejects(()=>LanPairingClient.exchange(token,(_)async{clientCalls++;return '';},
      localIpv4:'192.168.43.11',confirmed:true),'wrong /24 rejected before socket');
    await rejects(()=>LanPairingClient.exchange(token,(_)async{clientCalls++;return '';},
      localIpv4:testHostIp,confirmed:true),'same device rejected before socket');
    yes(clientCalls==0,'unconfirmed and unsafe addresses do not call application');
    for(final bad in [token+'A',token.replaceFirst('CDLAN1.','CDLAN2.'),
      modifyToken(token,(b){b[0]=8;b[1]=8;b[2]=8;b[3]=8;}),
      modifyToken(token,(b){b[0]=127;b[1]=0;b[2]=0;b[3]=1;}),
      modifyToken(token,(b){ByteData.sublistView(b).setUint16(4,80,Endian.big);}),
      modifyToken(token,(b){ByteData.sublistView(b).setUint64(54,_now()-1,Endian.big);}),
      modifyToken(token,(b){ByteData.sublistView(b).setUint64(54,_now()+3600,Endian.big);}),
      modifyToken(token,(b){b.fillRange(22,54,0);})]){
      await rejects((){LanPairingClient.inspect(bad);},'malformed, unsafe or expired QR rejected');
    }
    final wrongKey=modifyToken(token,(b){b[22]^=1;});
    await rejects(()=>viaLoopback(wrongKey,fixture.actualPort,
      (_)async{clientCalls++;return signal('answer',testClientIp);}), 'wrong key rejected by server-first proof');
    yes(!fixture.host.isClaimed&&!fixture.host.completedSuccessfully&&accepted==0,'wrong key cannot claim invitation or import offer');
    final w=_WireToken.parse(token),raw=_Channel(await Socket.connect(InternetAddress.loopbackIPv4,fixture.actualPort));
    try {
      await raw.read(68,_handshakeTimeout);
      final cn=_random(16),oldServerNonce=Uint8List(16);
      await raw.write(_concat([cn,_proof(w,'client',oldServerNonce,cn)]),_handshakeTimeout);
    } finally {w.clear();await raw.close(graceful:true);}
    await Future<void>.delayed(const Duration(milliseconds:150));
    yes(!fixture.host.isClaimed&&!fixture.host.completedSuccessfully&&accepted==0,'replayed challenge proof does not claim invitation');
    await viaLoopback(token,fixture.actualPort,(offer)async{
      clientCalls++;yes(offer==signal('offer',testHostIp),'authenticated encrypted offer delivered');
      return signal('answer',testClientIp);
    });
    await fixture.host.done.timeout(const Duration(seconds:5));
    yes(accepted==1&&clientCalls==1&&received==signal('answer',testClientIp),
      'authenticated encrypted answer applied and acknowledgment received');
    yes(fixture.host.isClaimed&&fixture.host.isClosed&&fixture.host.completedSuccessfully,'one-use closes host listener after successful authenticated ACK');
    await rejects(()=>viaLoopback(token,fixture.actualPort,(_)async{clientCalls++;return signal('answer',testClientIp);}),
      'reused token cannot connect to closed listener');
    yes(accepted==1&&clientCalls==1,'one session only');
  }finally{await fixture.host.close();}
  final race=await loopbackHost((_)async{await Future<void>.delayed(const Duration(milliseconds:100));});
  try{
    Future<bool> tryJoin() async{
      try{await viaLoopback(race.token,race.actualPort,(_)async=>signal('answer',testClientIp));return true;}
      on LanPairingException{return false;}
    }
    final result=await Future.wait([tryJoin(),tryJoin()]);
    yes(result.where((v)=>v).length==1,'two competing authenticated clients: only one completes');
    await race.host.done.timeout(const Duration(seconds:5));
  }finally{await race.host.close();}
  for(final mode in ['wrongHello','tamper','oversized','truncated','silence']){
    await adversarialServer(mode);
  }
  for(final invalid in [
    signal('offer','8.8.8.8'),signal('offer','192.168.42.99'),
    signal('offer',testHostIp,extra:'m=video 9 UDP/TLS/RTP/SAVPF 96\r\n'),
    signal('offer',testHostIp,extra:'a=candidate:2 1 udp 1 192.168.42.10 9 typ srflx\r\n'),
    signal('offer',testHostIp,extra:'c=IN IP4 192.168.42.99\r\n'),
    List.filled(_maxSignal+1,'x').join()
  ]){
    await rejects((){_validateSignal(invalid,'offer',testHostIp,expectedIp:testHostIp);},
      'invalid signaling payload or destination refused');
  }
  final mismatch=await loopbackHost((_)=>throw StateError('Wrong inner SID must never reach handler.'));
  try{
    await rejects(()=>viaLoopback(mismatch.token,mismatch.actualPort,(_)async=>signal('answer',testClientIp,sid:'22222222222222222222222222222222')),
      'inner offer/answer session mismatch rejected');
  }finally{await mismatch.host.close();}
  final expired=await loopbackHost((_){});
  expired.host._timer?.cancel();
  // Private fixture accelerates the exact close path; real host TTL remains 120s.
  expired.host._timer=Timer(const Duration(milliseconds:30),()=>unawaited(expired.host.close()));
  await expired.host.done.timeout(const Duration(seconds:2));
  yes(expired.host.isClosed&&!expired.host.completedSuccessfully,'expiry cleanup closes listener without auth success');
  await rejects((){expired.host.token;},'expired host no longer exposes QR');
  stdout.writeln('LAN_FIXTURE_PASS');
}
''';

void main() {
  test('native LAN authenticated loopback, replay, bounds, timeout and expiry', () async {
    final tmp=await Directory('test').createTemp('.lan_pairing_fixture_');
    Process? process;
    try {
      final module=await File('lib/lan_pairing.dart').readAsString();
      final script=File(tmp.path+Platform.pathSeparator+'fixture.dart');
      // Generated source remains test-only and never enters production lib/ or APK.
      await script.writeAsString('$module\n$_fixture');
      process=await Process.start('dart',['run',script.path],runInShell:Platform.isWindows);
      final stdoutFuture=process.stdout.transform(SystemEncoding().decoder).join();
      final stderrFuture=process.stderr.transform(SystemEncoding().decoder).join();
      final code=await process.exitCode.timeout(const Duration(seconds:55));
      final out=await stdoutFuture,err=await stderrFuture;
      expect(code,0,reason:'$out\n$err');
      expect(out,contains('LAN_FIXTURE_PASS'));
      print(out);
    } finally {
      process?.kill();
      if(await tmp.exists())await tmp.delete(recursive:true);
    }
  },timeout:const Timeout(Duration(seconds:70)));
}
