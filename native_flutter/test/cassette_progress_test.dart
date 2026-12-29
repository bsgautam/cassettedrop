import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';
import '../lib/transfer.dart';
import '../lib/remembered_reconnect.dart';

void main(){
  test('remembered retries are quick initially and bounded at low frequency',(){expect(rememberedRetryDelay(1),const Duration(seconds:2));expect(rememberedRetryDelay(2),const Duration(seconds:5));expect(rememberedRetryDelay(3),const Duration(seconds:10));expect(rememberedRetryDelay(5),const Duration(seconds:45));expect(rememberedRetryDelay(30),const Duration(seconds:45));});
  test('unexpected loss retries only the matching remembered peer, never explicit disconnect',(){
    expect(shouldRetryRememberedLoss(requested:true,foreground:true,enabled:true,rememberedId:'known',activeId:'known'),true);
    expect(shouldRetryRememberedLoss(requested:false,foreground:true,enabled:true,rememberedId:'known',activeId:'known'),false);
    expect(shouldRetryRememberedLoss(requested:true,foreground:true,enabled:true,rememberedId:'known',activeId:'different'),false);
    expect(shouldRetryRememberedLoss(requested:true,foreground:false,enabled:true,rememberedId:'known',activeId:'known'),false);
    expect(shouldRetryRememberedLoss(requested:true,foreground:true,enabled:false,rememberedId:'known',activeId:'known'),false);
  });
  test('cassette percentage and spin follow real payload phases, not pending or verification',(){
    final outgoing=ActiveTransfer('send','out','fixture',1000);
    expect(cassetteTransferPercent(null),isNull);
    expect(cassetteTransferPercent(null,pending:true),0);
    expect(outgoing.payloadMoving,false);expect(cassetteTransferPercent(outgoing),0);
    outgoing.accepted=true;expect(outgoing.payloadMoving,true);
    outgoing.done=427;expect(cassetteTransferPercent(outgoing),42);
    outgoing.payloadFinished=true;expect(outgoing.payloadMoving,false);
    outgoing.done=1000;expect(cassetteTransferPercent(outgoing),99);
    outgoing.finalizing=true;expect(outgoing.payloadMoving,false);
    outgoing.canceled=true;expect(cassetteTransferPercent(outgoing),isNull);
    expect(cassetteTransferPercent(null,verified:true),100);
    expect(cassetteTransferPercent(null,verified:true,pending:true),0);
    final incoming=ActiveTransfer('recv','in','fixture',10);
    expect(incoming.payloadMoving,true);incoming.done=10;expect(incoming.payloadMoving,false);expect(cassetteTransferPercent(incoming),99);
    final empty=ActiveTransfer('recv','zero','empty',0);
    expect(empty.payloadMoving,false);expect(cassetteTransferPercent(empty),0);
  });
  testWidgets('cassette shows actual percent, stops motion at verification and honors reduced motion',(tester)async{
    Widget view(bool active,int? percent,bool reduced)=>MaterialApp(home:MediaQuery(
      data:MediaQueryData(disableAnimations:reduced),
      child:Center(child:SizedBox(width:220,height:130,child:CassetteDeck(active:active,percent:percent))),
    ));
    CassettePainter painter()=>tester.widget<CustomPaint>(find.descendant(of:find.byType(CassetteDeck),matching:find.byType(CustomPaint))).painter! as CassettePainter;
    await tester.pumpWidget(view(false,0,false));await tester.pump(const Duration(milliseconds:250));expect(painter().turns.value,0);expect(painter().percent,0);
    await tester.pumpWidget(view(true,42,false));await tester.pump(const Duration(milliseconds:350));await tester.pump(const Duration(milliseconds:350));
    expect(painter().turns.value,greaterThan(0));expect(painter().percent,42);
    await tester.pumpWidget(view(true,55,true));final frozen=painter().turns.value;await tester.pump(const Duration(milliseconds:500));expect(painter().turns.value,frozen);expect(painter().percent,55);
    await tester.pumpWidget(view(false,99,false));final verifying=painter().turns.value;await tester.pump(const Duration(milliseconds:500));expect(painter().turns.value,verifying);expect(painter().percent,99);
    await tester.pumpWidget(view(false,100,false));await tester.pumpAndSettle();expect(painter().percent,100);expect(painter().turns.value,verifying);
    await tester.pumpWidget(view(false,null,false));await tester.pumpAndSettle();expect(painter().percent,isNull);
  });
}
