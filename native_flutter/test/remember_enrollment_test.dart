import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import '../lib/remember_enrollment.dart';
import '../lib/remembered_vault.dart';
import '../lib/remembered_reconnect.dart';

const sid='0123456789abcdef0123456789abcdef';
final proof='a'*64;
RememberEnrollment make(String role,{bool remember=true,String? session,String? fingerprint})=>RememberEnrollment(sid:session??sid,proof:fingerprint??proof,role:role,localConsent:remember);
void main(){
  test('remembered interface selection is conservative and private only',(){
    const wifi=RememberedLanInterface('Wi-Fi','192.168.1.7'),vpn=RememberedLanInterface('VPN','10.0.0.3'),public=RememberedLanInterface('public','8.8.8.8');
    expect(chooseRememberedInterface([wifi,vpn,public],'Wi-Fi'),wifi);
    expect(chooseRememberedInterface([wifi,vpn],'missing'),isNull);
    expect(chooseRememberedInterface([wifi,public],'missing'),wifi);
    expect(chooseRememberedInterface([public],'public'),isNull);
  });
  test('mutual consent, proof, secure-storage preparation and commit derive same unique root',(){
    final host=make('offer'),phone=make('answer');
    final h=host.intent(),p=phone.intent();
    expect(h['remember'],true);expect(h['contribution'],isNot(p['contribution']));
    expect(()=>host.copyRootForSecureStore(),throwsStateError);
    final hp=host.receive(p)!,pp=phone.receive(h)!;
    expect(host.canPrepare,false);
    host.receive(pp);phone.receive(hp);
    expect(host.canPrepare,true);expect(phone.canPrepare,true);expect(host.copyRootForSecureStore(),phone.copyRootForSecureStore());
    final root=host.copyRootForSecureStore();
    expect(root,hasLength(32));expect(h['contribution'],isNot(encodeRememberRoot(root)));expect(p['contribution'],isNot(encodeRememberRoot(root)));
    final hPrep=host.markPrepared(),pPrep=phone.markPrepared();
    expect(host.canCommit,false);host.receive(pPrep);phone.receive(hPrep);
    expect(host.canCommit,true);expect(phone.canCommit,true);
    final hc=host.markCommitted(),pc=phone.markCommitted();
    expect(host.finished,false);host.receive(pc);phone.receive(hc);
    expect(host.finished,true);expect(phone.finished,true);host.close();phone.close();root.fillRange(0,root.length,0);
  });
  test('decline or absent second consent never derives/stores root',(){
    final a=make('offer'),b=make('answer',remember:false);
    final ha=a.intent(),hb=b.intent();
    expect(hb.containsKey('contribution'),false);expect(a.receive(hb),isNull);expect(b.receive(ha),isNull);
    expect(a.closed,true);expect(b.closed,true);expect(a.canPrepare,false);expect(()=>a.copyRootForSecureStore(),throwsStateError);
  });
  test('tampered proof, wrong role/session, duplicate or early commit fail closed',(){
    final a=make('offer'),b=make('answer');final x=a.intent(),y=b.intent();
    final ap=a.receive(y)!,bp=b.receive(x)!;b.receive(ap);
    expect(()=>a.receive({...bp,'tag':'A'*43}),throwsStateError);expect(a.closed,true);
    final c=make('offer'),d=make('answer',session:'f'*32);c.intent();final di=d.intent();expect(()=>c.receive(di),throwsStateError);
    final e=make('offer'),f=make('answer');e.intent();final fi=f.intent();e.receive(fi);expect(()=>e.receive(fi),throwsStateError);
    final g=make('offer');g.intent();expect(()=>g.receive({'t':rememberedCapability,'stage':'committed','sid':sid,'role':'answer','tag':'A'*43}),throwsStateError);
    for(final s in [a,b,c,d,e,f,g])s.close();
  });
  test('root is session and full-fingerprint bound; record serialization verifies root ID',(){
    List<int> derive(String fingerprint){
      final a=make('offer',fingerprint:fingerprint),b=make('answer',fingerprint:fingerprint);final x=a.intent(),y=b.intent();
      final ap=a.receive(y)!,bp=b.receive(x)!;a.receive(bp);b.receive(ap);final root=a.copyRootForSecureStore();a.close();b.close();return root;
    }
    final root=derive(proof),other=derive('b'*64);expect(root,isNot(other));
    final record=RememberedRecord.create(root:root,peerName:'Phone',interfaceName:'Wi-Fi',allowAutoReceive:true);
    final read=RememberedRecord.fromVaultJson(jsonEncode(record.toVaultJson()));
    expect(read.id,record.id);expect(read.copyRoot(),root);expect(read.allowAutoReceive,true);
    final altered=record.toVaultJson()..['id']='wrong';expect(()=>RememberedRecord.fromVaultJson(jsonEncode(altered)),throwsStateError);
    expect(record.toString(),isNot(contains(encodeRememberRoot(root))));record.erase();read.erase();
  });
}
