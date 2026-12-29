import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/appearance.dart';
import '../lib/main.dart';
import '../lib/mini_pill.dart';
import '../lib/transfer.dart';
class FakeMiniApi implements MiniWindowApi{
  Completer<bool>? delayedEnter,delayedPin;
  bool enterOk=true,restoreOk=true,pinOk=true;
  int enters=0;final List<bool> restores=[],pins=[];
  @override Future<bool> enter()async{enters++;return delayedEnter==null?enterOk:await delayedEnter!.future;}
  @override Future<bool> restore({required bool userInitiated})async{restores.add(userInitiated);return restoreOk;}
  @override Future<bool> setPinned(bool pinned)async{pins.add(pinned);return delayedPin==null?pinOk:await delayedPin!.future;}
}
class MiniFixtureController extends TransferController{
  @override Future<void> initialize()async{}
  void setTransfer(ActiveTransfer? value){transfer=value;notifyListeners();}
}
void main(){
  test('transfer ends while native enter is pending: restore once, no second entry or automatic pin',()async{
    final api=FakeMiniApi()..delayedEnter=Completer<bool>();
    final session=MiniModeSession(api);
    final entering=session.enter('session-a');
    expect(session.phase,MiniModePhase.entering);
    expect(await session.enter('session-b'),false);
    session.syncTransfer(null);
    api.delayedEnter!.complete(true);
    expect(await entering,false);
    expect(session.phase,MiniModePhase.normal);
    expect(api.restores,[false]);expect(api.pins,isEmpty);expect(api.enters,1);session.dispose();
  });
  test('pin is explicit, failed restore remains recoverable; native restore ignores stale pin response',()async{
    final api=FakeMiniApi();
    final session=MiniModeSession(api);
    expect(await session.enter('session-a'),true);expect(session.pinned,false);
    await session.togglePin();expect(session.pinned,true);expect(api.pins,[true]);
    api.restoreOk=false;
    expect(await session.restore(userInitiated:true),false);expect(session.phase,MiniModePhase.recovery);
    api.restoreOk=true;
    expect(await session.restore(userInitiated:true),true);expect(session.phase,MiniModePhase.normal);
    expect(await session.enter('session-b'),true);expect(session.pinned,false);
    api.delayedPin=Completer<bool>();
    final pinning=session.togglePin();
    session.nativeRestored();api.delayedPin!.complete(true);await pinning;
    expect(session.phase,MiniModePhase.normal);expect(session.pinned,false);
    session.dispose();
  });
  test('native recovery event during entry keeps explicit Restore available',()async{
    final api=FakeMiniApi()..delayedEnter=Completer<bool>();final session=MiniModeSession(api);
    final enter=session.enter('x');session.nativeRecoveryRequired();api.delayedEnter!.complete(false);await enter;
    expect(session.phase,MiniModePhase.recovery);
    expect(await session.restore(userInitiated:true),true);expect(session.phase,MiniModePhase.normal);session.dispose();
  });
  testWidgets('Home enters mini with same actual transfer and restores on change', (tester)async{
    final api=FakeMiniApi()..delayedEnter=Completer<bool>();
    final appearance=AppearanceController(fileProvider:()async=>throw StateError('unused'));
    appearance.settings=const AppearanceSettings(miniModeEnabled:true);
    final controller=MiniFixtureController();
    final t=ActiveTransfer('send','actual-fixture','file.txt',1024)..accepted=true..done=256;
    controller.transfer=t;
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1168,726);
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(AppearanceScope(controller:appearance,child:MaterialApp(theme:cassetteTheme(Brightness.dark,cassetteDefaultAccent),home:Home(desktopPreview:true,controllerOverride:controller,miniWindowOverride:api))));
    await tester.pump(const Duration(milliseconds:300));
    expect(find.text('Mini Mode').hitTestable(),findsOneWidget);
    await tester.tap(find.text('Mini Mode'));await tester.pump();
    expect(api.enters,1);expect(identical(controller.transfer,t),true);
    // Model native resize arriving before method response. Normal scaffold must
    // not overflow in the tiny HWND, and transfer remains the very same object.
    tester.view.physicalSize=const Size(340,84);await tester.pump();
    expect(find.byType(CassetteMiniPill),findsOneWidget);
    api.delayedEnter!.complete(true);await tester.pump();
    expect(find.text('Sending · 25%'),findsOneWidget);expect(tester.takeException(),isNull);
    controller.setTransfer(null);
    tester.view.physicalSize=const Size(1168,726);await tester.pump();await tester.pump(const Duration(milliseconds:300));
    expect(api.restores,[false]);expect(find.byType(CassetteMiniPill),findsNothing);
    expect(find.text('Share'),findsOneWidget);expect(tester.takeException(),isNull);
  });
}
