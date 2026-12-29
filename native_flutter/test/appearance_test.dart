import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/appearance.dart';
void main(){
  test('hex input accepts only opaque six-digit colors and persisted defaults are dark teal',(){
    expect(accentHex(parseAccent('#ab12ef')!),'#AB12EF');
    for(final bad in ['#abc','#00FF00FF','xyz123','-12345',''])expect(parseAccent(bad),isNull);
    final defaults=AppearanceSettings.fromJson({'theme':'hidden','accent':'bad'});
    expect(defaults.mode,ThemeMode.dark);expect(defaults.accent,cassetteDefaultAccent);
    final value=AppearanceSettings.fromJson({'theme':'system','accent':'#002244'});
    expect(value.mode,ThemeMode.system);expect(accentHex(value.accent),'#002244');
  });
  test('light and dark palettes keep selected accents readable and preserve default brand',(){
    for(final brightness in Brightness.values){
      for(final accent in [...cassetteAccentPresets,Colors.white,Colors.black,const Color(0xff777777)]){
        final p=CassettePalette.forTheme(brightness,accent);
        for(final background in [p.background,p.surface,p.tapeBody])expect(contrastRatio(p.accent,background),greaterThanOrEqualTo(4.5));
        expect(contrastRatio(p.accentInk,p.accent),greaterThanOrEqualTo(4.5));
        expect(contrastRatio(p.success,p.connectedChip),greaterThanOrEqualTo(4.5));
      }
    }
    final p=CassettePalette.forTheme(Brightness.dark,cassetteDefaultAccent);
    expect(p.background,const Color(0xff0a1524));expect(p.surface,const Color(0xff122539));expect(p.accent,cassetteDefaultAccent);
    expect(cassetteTheme(Brightness.light,cassetteDefaultAccent).brightness,Brightness.light);
  });
  test('appearance updates survive reopening and serialize rapid changes',()async{
    final dir=await Directory.systemTemp.createTemp('cassette-appearance-test-');
    final path=File('${dir.path}${Platform.pathSeparator}appearance-v1.json');
    final controller=AppearanceController(fileProvider:()async=>path);
    final reopened=AppearanceController(fileProvider:()async=>path);
    try{
      await controller.load();
      final a=controller.set(const AppearanceSettings(mode:ThemeMode.light,accent:Color(0xff000000)));
      final b=controller.set(const AppearanceSettings(mode:ThemeMode.system,accent:Color(0xff123abc)));
      await Future.wait([a,b]);expect(controller.persistenceError,isNull);
      await reopened.load();expect(reopened.settings.mode,ThemeMode.system);expect(accentHex(reopened.settings.accent),'#123ABC');
      await path.writeAsString('broken json');
      final corrupt=AppearanceController(fileProvider:()async=>path);
      await corrupt.load();expect(corrupt.settings.mode,ThemeMode.dark);expect(corrupt.persistenceError,isNotNull);corrupt.dispose();
    }finally{controller.dispose();reopened.dispose();await dir.delete(recursive:true);}
  });
  testWidgets('appearance controls permit mode and validated custom accent changes',(tester)async{
    final model=AppearanceController(fileProvider:()async=>throw const FileSystemException('Test storage unavailable'));
    addTearDown(model.dispose);
    await tester.pumpWidget(AppearanceScope(controller:model,child:AnimatedBuilder(animation:model,builder:(context,_)=>MaterialApp(
      theme:cassetteTheme(Brightness.light,model.settings.accent),
      darkTheme:cassetteTheme(Brightness.dark,model.settings.accent),
      themeMode:model.settings.mode,home:const Scaffold(body:SingleChildScrollView(child:AppearancePanel())),
    ))));
    await tester.tap(find.text('Light'));await tester.pumpAndSettle();expect(model.settings.mode,ThemeMode.light);
    await tester.tap(find.text('Custom accent color'));await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField),'#123');await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton,'Apply')).onPressed,isNull);
    await tester.enterText(find.byType(TextFormField),'#36AB90');await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));await tester.pumpAndSettle();
    expect(accentHex(model.settings.accent),'#36AB90');
    await tester.tap(find.text('Reset accent'));await tester.pumpAndSettle();
    expect(model.settings.accent,cassetteDefaultAccent);
    expect(tester.takeException(),isNull);
  });
}
