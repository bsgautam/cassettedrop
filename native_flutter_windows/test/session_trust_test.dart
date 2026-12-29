import 'package:flutter_test/flutter_test.dart';
import '../lib/session_trust.dart';
import '../lib/transfer.dart';

const sid='0123456789abcdef0123456789abcdef';
final proof='a'*64,otherProof='b'*64;
void identity(SessionTrustState g,int epoch,{String peer='Phone',String? proofValue,bool connected=true,bool hello=true,String session=sid}){
  g.updateIdentity(epoch,sid:session,peer:peer,proof:proofValue??proof,connected:connected,helloValidated:hello);
}
void main(){
  test('quick consent alone, early channel/hello and pre-ack offers cannot auto-accept',(){
    final g=SessionTrustState()..reset(1)..beginQuick(1,autoSave:true);
    expect(g.enabled,false);expect(g.reserveAutoReceive(1),false);
    identity(g,1,hello:false);expect(g.enabled,false);
    identity(g,1);expect(g.quickAuthenticated,false);expect(g.reserveAutoReceive(1),false);
    g.completeQuick(1,sid,proof);
    expect(g.quickAuthenticated,true);expect(g.enabled,true);expect(g.reserveAutoReceive(1),true);
  });
  test('ack can arrive before hello or fingerprint; both are required',(){
    final g=SessionTrustState()..reset(2)..beginQuick(2,autoSave:true)..completeQuick(2,sid,proof);
    identity(g,2,hello:false,proofValue:'');expect(g.enabled,false);
    identity(g,2,hello:true,proofValue:'');expect(g.enabled,false);
    identity(g,2);expect(g.enabled,true);
  });
  test('quick consent must be explicit, can be turned off, and stale ack cannot enable another session',(){
    final g=SessionTrustState()..reset(3)..beginQuick(3,autoSave:false);
    identity(g,3);g.completeQuick(3,sid,proof);expect(g.quickAuthenticated,true);expect(g.enabled,false);
    g.reset(4);g.beginQuick(4,autoSave:true);identity(g,4);
    g.completeQuick(3,sid,proof);expect(g.enabled,false);g.completeQuick(4,sid,proof);expect(g.enabled,true);
    g.disable();expect(g.enabled,false);g.beginQuick(4,autoSave:true);expect(g.enabled,false);
    g.reset(5);identity(g,5);expect(g.enabled,false);expect(g.quickMode,false);
  });
  test('mismatched proof, changed peer, malformed hello revoke trust',(){
    final g=SessionTrustState()..reset(6)..beginQuick(6,autoSave:true);
    identity(g,6);g.completeQuick(6,sid,otherProof);expect(g.quickProofMismatch,true);expect(g.enabled,false);
    g.reset(7);g.beginQuick(7,autoSave:true);identity(g,7);g.completeQuick(7,sid,proof);expect(g.enabled,true);
    identity(g,7,peer:'Other');expect(g.enabled,false);expect(g.invalidated,true);
    g.reset(8);g.beginQuick(8,autoSave:true);identity(g,8);g.completeQuick(8,sid,proof);g.invalidate(8);
    expect(g.reserveAutoReceive(1),false);
  });
  test('manual grant needs explicit matching fingerprint and exact non-stale identity',(){
    final g=SessionTrustState()..reset(9);identity(g,9);
    final stale=g.manualTarget;expect(stale,isNotNull);expect(g.enabled,false);
    expect(()=>g.grantManual(stale,fingerprintMatched:false),throwsStateError);
    g.reset(10);identity(g,10);
    expect(()=>g.grantManual(stale,fingerprintMatched:true),throwsStateError);
    final target=g.manualTarget;g.grantManual(target,fingerprintMatched:true);expect(g.enabled,true);
    identity(g,10,proofValue:otherProof);expect(g.enabled,false);expect(()=>g.grantManual(target,fingerprintMatched:true),throwsStateError);
  });
  test('conservative session quota bounds auto-receive, then manual approval',(){
    final g=SessionTrustState()..reset(11)..beginQuick(11,autoSave:true);
    identity(g,11);g.completeQuick(11,sid,proof);
    expect(g.reserveAutoReceive(2*1024*1024*1024),true);
    expect(g.reserveAutoReceive(2*1024*1024*1024),true);
    expect(g.reserveAutoReceive(1),false);expect(g.quotaAvailable,false);
    g.reset(12);g.beginQuick(12,autoSave:true);identity(g,12);g.completeQuick(12,sid,proof);
    for(var i=0;i<SessionTrustState.maxAutoFiles;i++)expect(g.reserveAutoReceive(0),true);
    expect(g.reserveAutoReceive(0),false);
  });
  test('strict quick proof covers full SHA-256 DTLS fingerprint pair, not short display',(){
    final a='v=0\r\na=fingerprint:sha-256 '+List.filled(32,'AA').join(':')+'\r\n';
    final b='v=0\r\na=fingerprint:sha-256 '+List.filled(32,'BB').join(':')+'\r\n';
    final p=sdpFingerprintProof(a,b,strict:true);
    expect(p,hasLength(64));expect(p,sdpFingerprintProof(b,a,strict:true));
    expect(p,sdpFingerprintProof(a.toLowerCase(),b.toLowerCase(),strict:true));
    expect(sdpFingerprintProof(a,b+'a=fingerprint:sha-256 '+List.filled(32,'CC').join(':')+'\r\n',strict:true),isNull);
    expect(sdpFingerprintProof(a,'v=0\r\na=fingerprint:sha-256 AA\r\n',strict:true),isNull);
  });
}
