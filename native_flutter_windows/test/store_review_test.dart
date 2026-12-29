// Opt-in rendering fixture. Uses the real Home widgets, not a parallel mock UI.
// Run: flutter test --dart-define=CASSETTE_STORE_REVIEW=true --update-goldens test/store_review_test.dart
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/appearance.dart';
import '../lib/main.dart';
import '../lib/store_build.dart';

// Use installed runner fonts only for review captures. Flutter widget tests
// otherwise substitute Ahem blocks. No fonts enter app assets or artifacts.
Future<void> loadReviewFont(String family,String variable) async {
  final path=Platform.environment[variable];
  if(path==null||path.isEmpty)throw StateError('Missing $variable for opt-in theme review');
  final file=File(path);
  if(!file.existsSync()||file.lengthSync()<1024)throw StateError('Unavailable review font: $variable');
  final loader=FontLoader(family)..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  await loader.load();
}
void main(){
  final enabled=Platform.environment['CASSETTE_STORE_REVIEW']=='true';
  testWidgets('Microsoft Store actual Windows Home review',(tester)async{
    expect(cassetteDropStoreBuild,isTrue,reason:'The Store listing must use actual Store distribution UI');
    await tester.runAsync(()async{
      await loadReviewFont('CassetteReview','CASSETTE_THEME_TEXT_FONT');
      await loadReviewFont('MaterialIcons','CASSETTE_THEME_ICON_FONT');
    });
    final narrow=TextPainter(text:const TextSpan(text:'iiii',style:TextStyle(fontFamily:'CassetteReview',fontSize:16)),textDirection:TextDirection.ltr)..layout();
    final wide=TextPainter(text:const TextSpan(text:'WWWW',style:TextStyle(fontFamily:'CassetteReview',fontSize:16)),textDirection:TextDirection.ltr)..layout();
    expect(wide.width,greaterThan(narrow.width),reason:'Review font must not be monospaced Ahem blocks');
    narrow.dispose();wide.dispose();
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1440,900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model=AppearanceController(fileProvider:()async=>throw const FileSystemException('Review fixture: persistence disabled'));
    addTearDown(model.dispose);
    const boundary=Key('full-theme-review');
    final scenes=<({String name,ThemeMode mode,Color color,String tab})>[
      (name:'01-share',mode:ThemeMode.dark,color:cassetteDefaultAccent,tab:'Share'),
      (name:'02-custom-theme',mode:ThemeMode.dark,color:const Color(0xff8d47ff),tab:'Share'),
      (name:'03-history',mode:ThemeMode.light,color:cassetteDefaultAccent,tab:'History'),
      (name:'04-credits',mode:ThemeMode.dark,color:cassetteDefaultAccent,tab:'Credits'),
    ];
    for(final scene in scenes){
      model.settings=AppearanceSettings(mode:scene.mode,accent:scene.color);
      final brightness=scene.mode==ThemeMode.dark?Brightness.dark:Brightness.light;
      final base=cassetteTheme(brightness,scene.color);
      final theme=base.copyWith(textTheme:base.textTheme.apply(fontFamily:'CassetteReview'),
        primaryTextTheme:base.primaryTextTheme.apply(fontFamily:'CassetteReview'));
      await tester.pumpWidget(AppearanceScope(controller:model,child:MaterialApp(
        debugShowCheckedModeBanner:false,theme:theme,
        home:const RepaintBoundary(key:boundary,child:Home(desktopPreview:true)),
      )));
      await tester.pump(const Duration(milliseconds:300));await tester.pump();
      // Await real asset decoding before capturing the first frame.
      final homeContext=tester.element(find.byType(Home));
      await tester.runAsync(()async{
        await precacheImage(const AssetImage('assets/cassette-logo.png'),homeContext);
      });
      await tester.pumpAndSettle();
      expect(find.text('CassetteDrop'),findsWidgets);
      if(scene.tab!='Share'){
        await tester.tap(find.text(scene.tab).first);await tester.pump(const Duration(milliseconds:300));
      }
      if(scene.tab=='Credits'){
        expect(find.textContaining('Microsoft Store manages updates'),findsOneWidget);
        expect(find.textContaining('Windows checks official HTTPS release metadata'),findsNothing);
      }
      expect(tester.takeException(),isNull);
      await expectLater(find.byKey(boundary),matchesGoldenFile('goldens/store-${scene.name}.png'));
      await tester.pumpWidget(const SizedBox.shrink());await tester.pump();
    }
  },skip:!enabled);
}
