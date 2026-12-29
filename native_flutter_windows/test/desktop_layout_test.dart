import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';
import '../lib/transfer.dart';
import '../lib/pair_qr.dart';
void main(){
 testWidgets('cassette rotation is active only during transfer and honors reduced motion',(tester)async{
   Widget view(bool active,bool reduced)=>MaterialApp(home:MediaQuery(data:MediaQueryData(disableAnimations:reduced),child:Center(child:SizedBox(width:220,height:130,child:CassetteDeck(active:active)))));
   double angle()=>(tester.widget<CustomPaint>(find.descendant(of:find.byType(CassetteDeck),matching:find.byType(CustomPaint))).painter! as CassettePainter).turns.value;
   await tester.pumpWidget(view(false,false));await tester.pump(const Duration(milliseconds:300));
   expect(angle(),0);
   await tester.pumpWidget(view(true,false));await tester.pump(const Duration(milliseconds:350));await tester.pump(const Duration(milliseconds:350));
   expect(angle(),greaterThan(0));
   await tester.pumpWidget(view(true,true));final frozen=angle();await tester.pump(const Duration(milliseconds:500));expect(angle(),frozen);
   await tester.pumpWidget(view(false,false));final inactive=angle();await tester.pump(const Duration(milliseconds:500));expect(angle(),inactive);
 });
 for(final size in [const Size(1130,808),const Size(1280,720),const Size(1168,726),const Size(934.4,580.8)]) {
   testWidgets('desktop viewport lays out two internal panels at ${size.width}x${size.height}',(tester)async{
      final dpr=size.width<1000?1.25:1.0;
      tester.view.devicePixelRatio=dpr;
      tester.view.physicalSize=Size(size.width*dpr,size.height*dpr);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home:Home(desktopPreview:true)));
      await tester.pumpAndSettle();
      expect(find.text('Choose files'),findsOneWidget);
      expect(find.byWidgetPredicate((w)=>w is Image&&w.image is AssetImage&&(w.image as AssetImage).assetName=='assets/cassette-logo.png'),findsOneWidget);
      expect(find.text('PAIR A DEVICE'),findsOneWidget);
      expect(find.text('Share'),findsOneWidget);
      expect(find.byKey(const PageStorageKey('share-desktop-left')),findsOneWidget);
      expect(find.byKey(const PageStorageKey('share-desktop-right')),findsOneWidget);
      expect(find.text('CassetteDrop © 2026 Bhopendra Singh Gautam').hitTestable(),findsOneWidget);
      expect(find.byKey(const Key('manual-link-input')),findsNothing);
      expect(find.text('Manual pairing'),findsNothing);
      expect(find.text('Quick pair').hitTestable(),findsOneWidget);
      expect(tester.takeException(),isNull);
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Transfer history').hitTestable(),findsOneWidget);
      expect(tester.takeException(),isNull);
      await tester.tap(find.text('Credits'));await tester.pumpAndSettle();
      expect(find.text('Credits & About').hitTestable(),findsOneWidget);
      expect(find.text('Version 0.1.9 • Native Windows'),findsOneWidget);
      await tester.scrollUntilVisible(find.text('PRIVACY'),250,scrollable:find.byType(Scrollable).first);
      expect(find.text('PRIVACY').hitTestable(),findsOneWidget);
      expect(find.textContaining('Windows checks official HTTPS release metadata'),findsOneWidget);
      await tester.tap(find.text('Settings'));await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('SAVE LOCATION'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('SAVE LOCATION').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('DEVICE IDENTITY'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('DEVICE IDENTITY').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('CONNECTION DIAGNOSTICS'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('CONNECTION DIAGNOSTICS').hitTestable(),findsOneWidget);expect(tester.takeException(),isNull);
   });
 }
 testWidgets('compact resized Windows viewport keeps Quick Pair and controls accessible',(tester)async{
   tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(544,368);
   addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
   await tester.pumpWidget(const MaterialApp(home:Home(desktopPreview:true)));await tester.pumpAndSettle();
   final list=find.byKey(const PageStorageKey('share-compact-list'));
   expect(list,findsOneWidget);
   expect(find.text('Quick pair').hitTestable(),findsOneWidget);
   final scrollable=find.descendant(of:list,matching:find.byType(Scrollable)).first;
   expect(find.text('Manual pairing'),findsNothing);
   final choose=find.text('Choose files');
   if(choose.evaluate().isEmpty)await tester.scrollUntilVisible(choose,100,scrollable:scrollable);
   await tester.ensureVisible(choose);await tester.pumpAndSettle();
   expect(choose.hitTestable(),findsOneWidget);
   expect(tester.takeException(),isNull);
   await tester.tap(find.text('History'));await tester.pumpAndSettle();
   expect(find.text('Transfer history').hitTestable(),findsOneWidget);expect(tester.takeException(),isNull);
   await tester.tap(find.text('Credits'));await tester.pumpAndSettle();
   expect(find.text('Credits & About').hitTestable(),findsOneWidget);
   await tester.tap(find.text('Settings'));await tester.pumpAndSettle();
   await tester.scrollUntilVisible(find.text('SAVE LOCATION'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('SAVE LOCATION').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('DEVICE IDENTITY'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('DEVICE IDENTITY').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('CONNECTION DIAGNOSTICS'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('CONNECTION DIAGNOSTICS').hitTestable(),findsOneWidget);expect(tester.takeException(),isNull);
 });
 for(final fails in [false,true]){
   testWidgets('IP selection shows progress then ${fails?'failure and retry':'automatic QR and reopen fallback'}',(tester)async{
     tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1168,726);
     addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
     final fixture=QuickFixtureController(fails);
     await tester.pumpWidget(MaterialApp(home:Home(desktopPreview:true,controllerOverride:fixture,lanAddressProvider:()async=>['192.168.4.12'])));
     await tester.pumpAndSettle();await tester.tap(find.text('Quick pair'));await tester.pumpAndSettle();
     expect(find.text('Remember this device'),findsOneWidget);
     expect(find.text('Auto-receive on future connections'),findsOneWidget);
     if(!fails){await tester.tap(find.text('Remember this device'));await tester.pumpAndSettle();await tester.tap(find.text('Auto-receive on future connections'));await tester.pumpAndSettle();}
     await tester.ensureVisible(find.text('Create & auto-save • 192.168.4.12'));
     await tester.tap(find.text('Create & auto-save • 192.168.4.12'));await tester.pump();await tester.pump(const Duration(milliseconds:200));
     expect(find.text('Preparing…'),findsOneWidget);
     expect(find.text('Cancel setup'),findsOneWidget);
     await tester.pump(const Duration(milliseconds:450));await tester.pumpAndSettle();
     expect(fixture.selected,'192.168.4.12');expect(fixture.autoSaveRequested,true);expect(fixture.rememberRequested,!fails);expect(fixture.futureAutoReceiveRequested,!fails);
     if(fails){
       expect(find.text('No host candidate for selected adapter. Retry Quick Pair.'),findsWidgets);
       expect(find.text('Quick pair').hitTestable(),findsOneWidget);
       expect(find.byType(PairQrView),findsNothing);
     }else{
       expect(find.byType(PairQrView),findsOneWidget);
       expect(tester.getSize(find.byType(PairQrView)).width,lessThanOrEqualTo(248));
       await tester.tap(find.text('Close'));await tester.pumpAndSettle();
       expect(find.text('Show quick-pair QR').hitTestable(),findsOneWidget);
       await tester.tap(find.text('Show quick-pair QR'));await tester.pumpAndSettle();
       expect(find.byType(PairQrView),findsOneWidget);
     }
     expect(tester.takeException(),isNull);
   });
 }
}
class QuickFixtureController extends TransferController{
  final bool fails;
  String? selected;
  QuickFixtureController(this.fails);
  @override Future<void> initialize()async{}
  bool autoSaveRequested=false,rememberRequested=false,futureAutoReceiveRequested=false;
  @override Future<void> createQuickInvite(String ip,{bool autoSave=false,bool remember=false,bool futureAutoReceive=false})async{
    autoSaveRequested=autoSave;rememberRequested=remember;futureAutoReceiveRequested=futureAutoReceive;
    selected=ip;pairing=true;status='Gathering local Wi-Fi route…';notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds:500));
    pairing=false;
    if(fails){status='Not connected';notifyListeners();throw StateError('No host candidate for selected adapter. Retry Quick Pair.');}
    quickToken='CDLAN1.'+('A'*83);quickExpiresAt=DateTime.now().add(const Duration(minutes:2));status='Waiting for phone';notifyListeners();
  }
}
