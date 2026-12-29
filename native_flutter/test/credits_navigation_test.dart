import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';
void main(){
  testWidgets('Android Credits is separate from Share and Settings',(tester)async{
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(390,844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const CassetteDropApp());await tester.pumpAndSettle();
    expect(find.text('Manual pairing'),findsNothing);
    expect(find.text('Choose files'),findsOneWidget);
    expect(find.text('Scan QR'),findsOneWidget);
    await tester.tap(find.text('Credits'));await tester.pumpAndSettle();
    expect(find.text('Credits & About').hitTestable(),findsOneWidget);
    expect(find.text('Version 0.1.3 • Native Android'),findsOneWidget);
    expect(find.text('© 2026 Bhopendra Singh Gautam'),findsOneWidget);
    expect(find.text('Choose files'),findsNothing);
    await tester.tap(find.text('Settings'));await tester.pumpAndSettle();
    expect(find.text('DEVICE IDENTITY').hitTestable(),findsOneWidget);
    expect(find.text('Credits & About'),findsNothing);
    expect(tester.takeException(),isNull);
  });
}
