// Opt-in rendering fixture. Uses the real Home widgets, not a parallel mock UI.
// Run: flutter test --dart-define=CASSETTE_THEME_REVIEW=true --update-goldens test/theme_review_test.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/appearance.dart';
import '../lib/main.dart';

void main(){
  const enabled=bool.fromEnvironment('CASSETTE_THEME_REVIEW');
  testWidgets('Windows desktop theme review actual Home view',(tester)async{
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1170,764);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model=AppearanceController(fileProvider:()async=>throw const FileSystemException('Review fixture: persistence disabled'));
    addTearDown(model.dispose);
    const boundary=Key('full-theme-review');
    for(final mode in [ThemeMode.dark,ThemeMode.light]){
      for(final color in [cassetteDefaultAccent,const Color(0xffff2d46),const Color(0xff8d47ff),const Color(0xffffff00)]){
        // Keep all views disconnected; no peer, files or network operation.
        model.settings=AppearanceSettings(mode:mode,accent:color);
        final brightness=mode==ThemeMode.dark?Brightness.dark:Brightness.light;
        final theme=cassetteTheme(brightness,color);
        await tester.pumpWidget(AppearanceScope(controller:model,child:MaterialApp(
          debugShowCheckedModeBanner:false,theme:theme,
          home:const RepaintBoundary(key:boundary,child:Home(desktopPreview:true)),
        )));
        await tester.pump(const Duration(milliseconds:300));
        await tester.pump();
        final context=tester.element(find.byType(Home));
        final actual=CassettePalette.of(context);
        expect(actual.background,CassettePalette.forTheme(brightness,color).background);
        expect(Theme.of(context).scaffoldBackgroundColor,actual.background);
        expect(find.text('CassetteDrop'),findsWidgets);
        expect(tester.takeException(),isNull);
        final name='${mode.name}-${accentHex(color).substring(1).toLowerCase()}';
        await expectLater(find.byKey(boundary),matchesGoldenFile('goldens/theme-review-$name-share.png'));
        await tester.tap(find.text('Settings').first);await tester.pump(const Duration(milliseconds:300));
        expect(tester.takeException(),isNull);
        await expectLater(find.byKey(boundary),matchesGoldenFile('goldens/theme-review-$name-settings.png'));
        await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
      }
    }
  },skip:!enabled);
}
