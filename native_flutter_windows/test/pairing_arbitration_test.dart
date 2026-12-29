import 'package:flutter_test/flutter_test.dart';
import '../lib/pairing_arbitration.dart';
import '../lib/transfer.dart';
void main(){
 test('controller reserves fresh pairing and clears stale QR across repeated cycles',()async{
   final controller=TransferController();
   try{
     controller.role='offer';controller.quickToken='old-fixture';controller.quickExpiresAt=DateTime.now().add(const Duration(minutes:2));
     final first=(await controller.beginExplicitPairing())!;expect(controller.quickToken,isNull);expect(controller.role,isNull);
     expect(await controller.beginExplicitPairing(),isNull);
     controller.finishExplicitPairing(first);controller.role='offer';controller.quickToken='second-fixture';
     final second=(await controller.beginExplicitPairing())!;expect(second,isNot(first));expect(controller.quickToken,isNull);
     controller.finishExplicitPairing(first);expect(controller.canStartExplicitPairing,false);
     controller.finishExplicitPairing(second);expect(controller.canStartExplicitPairing,true);
   }finally{controller.dispose();}
 });
 test('explicit ticket invalidates older remembered generation before any async dialog',(){
  final p=PairingArbitration();final old=p.rememberedGeneration;
  expect(p.rememberedAllowed(old),true);final ticket=p.beginExplicit()!;
  expect(p.rememberedAllowed(old),false);expect(p.beginExplicit(),isNull);
  p.invalidateRemembered();expect(p.explicitCurrent(ticket),true);
  p.finishExplicit(ticket);expect(p.rememberedAllowed(old),false);
  final current=p.rememberedGeneration;expect(p.rememberedAllowed(current),true);
  final fresh=p.beginExplicit()!;p.finishExplicit(ticket);expect(p.explicitCurrent(fresh),true);
  p.finishExplicit(fresh);expect(p.rememberedAllowed(current),false);
 });
 test('live role or token blocks discovery even while pairing spinner is false',(){
  bool idle({String? role,String? token,bool explicit=false,bool starting=false})=>pairingSlotIdle(connected:false,pairing:false,role:role,token:token,starting:starting,transferring:false,explicitBusy:explicit);
  expect(idle(),true);expect(idle(role:'offer'),false);expect(idle(token:'qr'),false);expect(idle(explicit:true),false);expect(idle(starting:true),false);
 });
 test('used, connected, expired and canceled QR states are distinct, old QR never displays new token',(){
  final now=DateTime.utc(2026,1,1),expiry=now.add(const Duration(seconds:120));
  QuickInviteViewState view({String? active,String? used,bool auth=false,bool claimed=false,DateTime? at})=>quickInviteView(token:'old',expiry:expiry,now:at??now,activeToken:active,consumedToken:used,authenticated:auth,claimed:claimed);
  expect(view(active:'old'),QuickInviteViewState.waiting);
  expect(view(active:'old',claimed:true),QuickInviteViewState.connecting);
  expect(view(used:'old'),QuickInviteViewState.connecting);
  expect(view(used:'old',auth:true),QuickInviteViewState.connected);
  expect(view(active:'new'),QuickInviteViewState.canceled);
  expect(view(active:'old',at:expiry),QuickInviteViewState.expired);
 });
}
