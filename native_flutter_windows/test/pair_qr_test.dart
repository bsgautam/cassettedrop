import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import '../lib/pair_qr.dart';
import '../lib/transfer.dart';

void main(){
  test('realistic SDP offer gets a complete black/white QR with 4-module quiet zone',(){
    // Synthetic representative fields; this is not a live offer or private invite.
    final random=Random(712);
    String hexPart(int length)=>List.generate(length,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join(':').toUpperCase();
    String token(int length)=>String.fromCharCodes(List.generate(length,(_)=>65+random.nextInt(26)));
    final sdp=['v=0','o=- 847238028447 2 IN IP4 127.0.0.1','s=-','t=0 0','a=group:BUNDLE 0','a=msid-semantic: WMS','m=application 9 UDP/DTLS/SCTP webrtc-datachannel','c=IN IP4 0.0.0.0','a=ice-ufrag:${token(8)}','a=ice-pwd:${token(24)}','a=fingerprint:sha-256 ${hexPart(32)}','a=setup:actpass','a=mid:0','a=sctp-port:5000','a=max-message-size:262144',for(var i=1;i<=8;i++)'a=candidate:${random.nextInt(100000000)} 1 udp 2122260223 192.0.2.$i ${50000+i} typ host generation 0 network-id $i network-cost 10','a=end-of-candidates',''].join('\r\n');
    final code=PairCode('offer','0123456789abcdef0123456789abcdef',sdp);
    final payload=code.compactLink;
    expect(payload.length,lessThan(code.link.length));
    expect(PairCode.parse(payload).sdp,sdp);
    final matrix=PairQrMatrix(payload);
    expect(matrix.version,inInclusiveRange(1,40));
    expect(matrix.paddedCount,matrix.moduleCount+8);
    for(var i=0;i<matrix.paddedCount;i++){
      for(var j=0;j<4;j++){
        expect(matrix.darkAt(i,j),false);
        expect(matrix.darkAt(j,i),false);
        expect(matrix.darkAt(i,matrix.paddedCount-1-j),false);
        expect(matrix.darkAt(matrix.paddedCount-1-j,i),false);
      }
    }
    expect(matrix.darkAt(4,4),true); // first finder pattern
    expect(matrix.pixelsPerModule(600,1),greaterThanOrEqualTo(3));
    expect(matrix.pixelsPerModule(330,3),greaterThanOrEqualTo(3));
  });
}
