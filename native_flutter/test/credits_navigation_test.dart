import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';
void main(){
  for(final size in [const Size(390,844),const Size(360,800)]){
  testWidgets('Android Credits is separate from Share and Settings at $size',(tester)async{
    tester.view.devicePixelRatio=1;tester.view.physicalSize=size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const CassetteDropApp());await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'Share layout');
    expect(find.text('Manual pairing'),findsNothing);
    expect(find.text('Choose files'),findsOneWidget);
    expect(find.text('Scan QR'),findsOneWidget);
    await tester.tap(find.text('History'));await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'History layout');
    expect(find.text('Transfer history').hitTestable(),findsOneWidget);
    await tester.tap(find.text('Credits'));await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'Credits layout');
    expect(find.text('Credits & About').hitTestable(),findsOneWidget);
    expect(find.text('Version 0.1.6 • Native Android'),findsOneWidget);
    expect(find.text('© 2026 Bhopendra Singh Gautam'),findsOneWidget);
    expect(find.text('Choose files'),findsNothing);
    await tester.scrollUntilVisible(find.text('PRIVACY'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('PRIVACY').hitTestable(),findsOneWidget);
    expect(find.textContaining('Google may receive SDK diagnostics'),findsOneWidget);
    await tester.tap(find.text('Settings'));await tester.pumpAndSettle();
    expect(tester.takeException(),isNull,reason:'Settings layout');
    await tester.scrollUntilVisible(find.text('SAVE LOCATION'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('SAVE LOCATION').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('DEVICE IDENTITY'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('DEVICE IDENTITY').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('CONNECTION DIAGNOSTICS'),200,scrollable:find.byType(Scrollable).first);
    expect(find.text('CONNECTION DIAGNOSTICS').hitTestable(),findsOneWidget);
    expect(find.text('Credits & About'),findsNothing);
    expect(tester.takeException(),isNull);
  });
  }
}
