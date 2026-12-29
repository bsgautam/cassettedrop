// Compact view fixtures; native window geometry is separately verified.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/mini_pill.dart';

Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 340, height: 84, child: child),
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
      logo: const Icon(Icons.album),
      onRestore: () => restore++, onTogglePin: () => pin++, onCancel: () => cancel++,
    )));
    expect(find.text('Receiving · 42%'), findsOneWidget);
    expect(find.text('3.21 MiB/s'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byKey(
      const Key('mini-transfer-progress'))).value, 0.42);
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
      pinned: false, logo: const Icon(Icons.album),
      onRestore: () {}, onTogglePin: () {}, onCancel: () => cancel++,
    ));
    await tester.pumpWidget(view(false));
    expect(find.text('Finishing transfer…'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byKey(const Key('mini-transfer-progress'))).value,.99);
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
      pinned: false, logo: const Icon(Icons.album),
      onRestore: () => restore++, onTogglePin: () {}, onCancel: null,
    )));
    // Explicit user keyboard traversal; no automatic focus request.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(restore, 1);
  });

}
