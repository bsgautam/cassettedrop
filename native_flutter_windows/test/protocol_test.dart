import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import '../lib/transfer.dart';
void main(){
  const fixture=PairCode('offer','0123456789abcdef0123456789abcdef','v=0\r\na=ice-ufrag:abcd\r\na=fingerprint:sha-256 01:AA\r\na=candidate:123 1 udp 2122260223 192.0.2.1 8080 typ host\r\n');
  test('browser raw and packed pair links interoperate',(){
    final raw=PairCode.parse(fixture.link);expect(raw.sid,fixture.sid);expect(raw.sdp,fixture.sdp);
    final compact=origin+'/app/#cdq='+base64Url.encode(zlib.encode(utf8.encode(jsonEncode(fixture.toJson())))).replaceAll('=','');
    expect(PairCode.parse(compact).toJson(),fixture.toJson());expect(PairCode.parse(fixture.compactLink).toJson(),fixture.toJson());
  });
  test('reject malformed, wrong origin, oversized and decompression bomb',(){
    expect(()=>PairCode.parse('https://example.com/app/#pair='+fixture.token),throwsFormatException);
    expect(()=>PairCode.parse('pair=abc!'),throwsFormatException);
    expect(()=>PairCode.parse('pair='+'x'*200001),throwsFormatException);
    final bomb=base64Url.encode(zlib.encode(List<int>.filled(151000,65))).replaceAll('=','');
    expect(()=>PairCode.parse('cdq='+bomb),throwsFormatException);
  });
  test('same chained SHA-256 as browser protocol',(){
    final first=digestChunk(Uint8List(32),List<int>.generate(32,(i)=>i));
    expect(hex(first),'bb2275c49f28ad52cae6d55e34a974a58c7a3ba26f976e8ecbbe7a536918dc73');
    expect(hex(digestChunk(first,utf8.encode('CassetteDrop'))),'7045b4e5c9df4368a1ae9344df3e348fd5fe7442472791d6a3974e8a2bdebd6d');
  });
  test('collision-safe native save preserves an existing destination',()async{
    final temp=await Directory.systemTemp.createTemp('cassettedrop-save-test-');
    try{
      final source=File(joinNativePath(temp.path,'source'));await source.writeAsBytes([1,2,3,4]);
      final folder=Directory(joinNativePath(temp.path,'Downloads'));await folder.create();
      final existing=File(joinNativePath(folder.path,'0000000000000000-CON'));await existing.writeAsBytes([9]);
      final values=['0000000000000000','1111111111111111'].iterator;
      final saved=await saveUniqueFile(source,folder,'CON',makeSuffix:(){values.moveNext();return values.current;});
      expect(await saved.readAsBytes(),[1,2,3,4]);expect(await existing.readAsBytes(),[9]);
    }finally{await temp.delete(recursive:true);}
  });
  test('safe filenames and opt-in trust defaults',(){
    expect(safeName('../foo/a.txt'), '_foo_a.txt');expect(safeName('...'),'received-file');expect(safeName('bad:name/thing'),'bad_name_thing');expect(utf8.encode(safeName('😁'*100)).length,lessThanOrEqualTo(180));
    final c=TransferController();expect(c.trustedAutoSave,false);expect(()=>c.trustForSession(true),throwsStateError);c.dispose();
  });
}
