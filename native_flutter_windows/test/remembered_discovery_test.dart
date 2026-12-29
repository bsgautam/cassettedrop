import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
String _testDart() {
 if (!Platform.isWindows) return 'dart';
 final roots=<String>[
  if (Platform.environment['FLUTTER_ROOT'] case final String root)
   '$root\\bin\\cache\\dart-sdk\\bin',
  ...(Platform.environment['PATH']??Platform.environment['Path']??'').split(';').where((x)=>x.isNotEmpty),
 ];
 for (final root in roots) {
  final dir=root.replaceAll('"','');
  for (final candidate in [
   '$dir\\dart.exe',
   '$dir\\cache\\dart-sdk\\bin\\dart.exe',
  ]) {
   final f=File(candidate);
   if(f.existsSync())return f.resolveSymbolicLinksSync();
  }
 }
 throw StateError('Flutter SDK dart.exe not found in FLUTTER_ROOT or discovery PATH.');
}
void main(){
 test('remembered discovery: real UDP loopback and reject cases',() async {
  final lib=File('lib/remembered_discovery.dart');
  final fixtureFile=File('lib/.remembered_fixture_${pid}.dart');
  try {
   await fixtureFile.writeAsString(await lib.readAsString()+"\nvoid _assert(bool yes,String name){if(!yes)throw StateError(name);stdout.writeln('PASS \$name');}\nFuture<void> _expectFail(Future<Object?> f,String name) async {try{await f;}catch(_){_assert(true,name);return;}throw StateError(name);}\nString _fixtureToken(){\n final b=Uint8List(62);b.setRange(0,4,[192,168,7,1]);final v=ByteData.view(b.buffer);v.setUint16(4,50000);b.setRange(6,54,List.generate(48,(_)=>_rng.nextInt(256)));v.setUint64(54,DateTime.now().millisecondsSinceEpoch~/1000+100);\n return 'CDLAN1.'+_b64(b);\n}\nFuture<void> main() async {\n final root=List<int>.generate(32,(i)=>i+1),bad=List<int>.filled(32,9);\n _assert(_neighbor('192.168.1.2','192.168.1.99'),'same subnet');\n _assert(!_neighbor('192.168.1.2','192.168.2.99'),'other subnet excluded');\n _assert(!_neighbor('192.168.1.2','8.8.8.8'),'public excluded');\n await _expectFail(RememberedDiscoveryClient.start(localIpv4:'127.0.0.2',root:root),'public API rejects loopback');\n await _expectFail(RememberedDiscoveryHost.start(localIpv4:'127.0.0.1',roots:{'p':root},createLease:(_,__)async=>throw _failed),'public host rejects loopback');\n final token=_fixtureToken();\n int calls=0,cancels=0;\n final host=await RememberedDiscoveryHost._start('127.0.0.1',{'p':root},(peer,remote) async{\n  _assert(peer=='p'&&remote=='127.0.0.2','authenticated peer identity and source');\n  calls++;if(calls==2)await Future<void>.delayed(const Duration(seconds:10));return RememberedLease(token,(){cancels++;});\n },true);\n try{\n  final c=await RememberedDiscoveryClient._start('127.0.0.2',root,true,'127.0.0.1');\n  _assert(await c.result==token,'actual UDP mutual auth and encrypted token');\n  _assert(calls==1,'only one lease allocated');await host.release('p');\n  _assert(cancels==1,'lease release calls cancel');\n  final wrong=await RememberedDiscoveryClient._start('127.0.0.2',bad,true,'127.0.0.1');\n  await _expectFail(wrong.result,'wrong root timeout');_assert(calls==1,'wrong key no lease');\n  final raw=await RawDatagramSocket.bind(InternetAddress('127.0.0.2'),0);\n  final packets=StreamController<Datagram>();\n  final sub=raw.listen((e){if(e==RawSocketEvent.read){Datagram? d;while((d=raw.receive())!=null){packets.add(d!);}}});\n  final it=StreamIterator(packets.stream);\n  try{\n   final q=_random(),source=[q,'127.0.0.2','\${raw.port}'];\n   final query=['q',q,_mac(root,'query',source)];\n   // malformed, oversized, spoofed-source MAC, then valid.\n   raw.send(Uint8List(700),InternetAddress('127.0.0.1'),rememberedDiscoveryPort);\n   raw.send(ascii.encode('bogus'),InternetAddress('127.0.0.1'),rememberedDiscoveryPort);\n   _send(raw,['q',q,_mac(root,'query',[q,'127.0.0.3','\${raw.port}'])],'127.0.0.1',rememberedDiscoveryPort);\n   _send(raw,query,'127.0.0.1',rememberedDiscoveryPort);\n   _assert(await it.moveNext().timeout(const Duration(seconds:2)),'authenticated challenge');\n   final a=_parse(it.current)!;\n   _assert(a[1]=='c'&&a[2]==q,'challenge is for exact query');\n   final t=[q,a[3],'127.0.0.2','\${raw.port}','127.0.0.1','\$rememberedDiscoveryPort'];\n   _assert(_check(root,'challenge',t,a[4]),'challenge transcript MAC');\n   _assert(calls==1,'no lease before proof');\n   _send(raw,['p',q,a[3],_mac(bad,'proof',t)],'127.0.0.1',rememberedDiscoveryPort);\n   await Future<void>.delayed(const Duration(milliseconds:60));\n   _assert(calls==1,'wrong proof no lease');\n   await Future<void>.delayed(const Duration(milliseconds:4100));\n   _send(raw,['p',q,a[3],_mac(root,'proof',t)],'127.0.0.1',rememberedDiscoveryPort);\n   _send(raw,query,'127.0.0.1',rememberedDiscoveryPort);\n   await Future<void>.delayed(const Duration(milliseconds:100));\n   _assert(calls==1,'stale and replay proof no lease');\n   final b=await _key(root,t);\n   final packet=await _aead.encrypt(utf8.encode(token),secretKey:b,nonce:List.filled(12,3),aad:_aad(t));\n   final tag=List<int>.from(packet.mac.bytes);tag[0]^=1;\n   await _expectFail(_aead.decrypt(crypt.SecretBox(packet.cipherText,nonce:packet.nonce,mac:crypt.Mac(tag)),secretKey:b,aad:_aad(t)),'tampered AEAD rejected');\n  }finally{await it.cancel();await sub.cancel();raw.close();await packets.close();}\n  final c2=await RememberedDiscoveryClient._start('127.0.0.2',root,true,'127.0.0.1');\n  _assert(await c2.result==token,'fresh query and 10s authenticated lease');\n  await host.revoke('p');_assert(cancels==2,'revoke cancels active lease');\n  final after=await RememberedDiscoveryClient._start('127.0.0.2',root,true,'127.0.0.1');\n  final canceled=_expectFail(after.result,'client cancel');\n  await after.cancel();await canceled;\n  _assert(calls==2,'revoked or canceled no new lease');\n }finally{await host.close();}\n stdout.writeln('REMEMBERED_DISCOVERY_PASS');\n}\n");
   final r=await Process.run(_testDart(),['run',fixtureFile.path]);
   expect(r.exitCode,0,reason:'${r.stdout}\n${r.stderr}');
   expect(r.stdout,contains('REMEMBERED_DISCOVERY_PASS'));
  } finally {if(await fixtureFile.exists())await fixtureFile.delete();}
 },timeout:const Timeout(Duration(minutes:2)));
}
