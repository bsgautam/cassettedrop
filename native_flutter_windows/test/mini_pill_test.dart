// Compact view fixtures; native window geometry is separately verified.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/mini_pill.dart';
import '../lib/cassette_deck.dart';

Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 280, height: 133, child: child),
    )),
  ),
);

void main() {
  testWidgets('compact pill displays actual progress and explicit controls', (tester) async {
    int restore = 0, pin = 0, cancel = 0;
    await tester.pumpWidget(host(CassetteMiniPill(
      transfer: const MiniTransferView(receiving: true, fraction: 0.42,
        speed: '3.21 MiB/s', finalizing: false),
      pinned: false,
      
      onRestore: () => restore++, onTogglePin: () => pin++, onCancel: () => cancel++,
    )));
    expect(find.text('Receiving'), findsOneWidget);
    final deck=tester.widget<CassetteDeck>(find.byType(CassetteDeck));expect(deck.tight,true);expect(deck.percent,42);expect(deck.active,true);
    expect(find.text('3.21 MiB/s'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator),findsNothing);
    final painter=tester.widget<CustomPaint>(find.descendant(of:find.byType(CassetteDeck),matching:find.byType(CustomPaint))).painter! as CassettePainter;
    await tester.pump(const Duration(milliseconds:300));await tester.pump(const Duration(milliseconds:300));expect(painter.turns.value,greaterThan(0));
    expect(find.byTooltip('Pin above windows'), findsOneWidget);
    expect(pin, 0);
    await tester.tap(find.byKey(const Key('mini-pin')));
    await tester.tap(find.byKey(const Key('mini-cancel')));
    await tester.tap(find.byKey(const Key('mini-restore')));
    expect([restore, pin, cancel], [1, 1, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('100 percent bytes does not imply completion; finalizing cannot cancel', (tester) async {
    int cancel = 0;
    Widget view(bool finalizing) => host(CassetteMiniPill(
      transfer: MiniTransferView(receiving: false, fraction: 1,
        speed: '3 MiB/s', finalizing: finalizing),
      pinned: false, 
      onRestore: () {}, onTogglePin: () {}, onCancel: () => cancel++,
    ));
    await tester.pumpWidget(view(false));
    expect(find.text('Finishing transfer…'), findsOneWidget);
    expect(tester.widget<CassetteDeck>(find.byType(CassetteDeck)).percent,99);
    expect(tester.widget<CassetteDeck>(find.byType(CassetteDeck)).active,false);
    await tester.pumpWidget(view(true));
    expect(find.text('Saving verified file…'), findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('mini-cancel'))).onPressed, isNull);
    expect(cancel, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Escape invokes Restore only when mini control has focus', (tester) async {
    int restore = 0;
    await tester.pumpWidget(host(CassetteMiniPill(
      transfer: const MiniTransferView(receiving: false, fraction: 0.1, speed: '1 MiB/s', finalizing: false),
      pinned: false, 
      onRestore: () => restore++, onTogglePin: () {}, onCancel: null,
    )));
    // Explicit user keyboard traversal; no automatic focus request.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(restore, 1);
  });

  testWidgets('verified 100 stops reels; reduced motion respects real percent',(tester)async{
    Widget view(bool verified,bool reduced)=>host(CassetteMiniPill(
      transfer:MiniTransferView(receiving:true,fraction:verified?1:.63,speed:'5 MiB/s',finalizing:false,payloadMoving:!verified,verified:verified),
      pinned:false,onRestore:(){},onTogglePin:null,onCancel:(){},
    ),reduceMotion:reduced);
    CassettePainter painter()=>tester.widget<CustomPaint>(find.descendant(of:find.byType(CassetteDeck),matching:find.byType(CustomPaint))).painter! as CassettePainter;
    await tester.pumpWidget(view(false,true));await tester.pump(const Duration(milliseconds:500));
    expect(painter().percent,63);expect(painter().turns.value,0);
    await tester.pumpWidget(view(true,false));await tester.pump(const Duration(milliseconds:500));
    expect(find.text('Verified'),findsOneWidget);expect(painter().percent,100);expect(painter().turns.value,0);
    expect(find.byKey(const Key('mini-cancel')),findsNothing);expect(tester.takeException(),isNull);
  });
}
