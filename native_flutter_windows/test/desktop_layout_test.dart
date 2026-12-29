import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';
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
      expect(tester.takeException(),isNull);
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Transfer history').hitTestable(),findsOneWidget);
      expect(tester.takeException(),isNull);
   });
 }
}
