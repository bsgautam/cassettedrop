import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cassettedrop_native/store_build.dart';
import 'package:cassettedrop_native/update_banner.dart';
import 'package:cassettedrop_native/update_check.dart';
import 'package:cassettedrop_native/main.dart' as app;
import 'package:cassettedrop_native/appearance.dart';
import 'package:cassettedrop_native/transfer.dart';

class FakeVerifiedUpdate implements VerifiedWindowsUpdate {
  @override final WindowsReleaseManifest release;
  FakeVerifiedUpdate(String version)
      : release = WindowsReleaseManifest.parse(jsonEncode({
          'schema': 1, 'channel': windowsUpdateChannel,
          'platform': windowsUpdatePlatform, 'version': version,
          'tag': 'native-windows-preview-v$version',
          'asset': windowsUpdateInstallerAsset,
          'url': 'https://github.com/bsgautam/cassettedrop/releases/download/native-windows-preview-v$version/$windowsUpdateInstallerAsset',
          'sha256': '0' * 64, 'size': 100,
        }));
  @override String get version => release.version.toString();
  @override int get sizeBytes => release.sizeBytes;
  @override String get assetName => release.assetName;
  @override bool get isInstaller => true;
  @override Uri get releaseNotesUri => release.releaseNotesUri;
}


class _HomeFixture extends TransferController{
  @override Future<void> initialize()async{}
}
void main(){
  test('distribution flag defaults to independent updater outside Store build',(){
    expect(cassetteDropStoreBuild,const bool.fromEnvironment('CASSETTEDROP_STORE_BUILD',defaultValue:false));
  });
  testWidgets('Store variant never checks, exposes banner or starts download even when mounted directly',(tester)async{
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var checks=0,downloads=0;
    Widget view(bool busy)=>MaterialApp(home:Scaffold(body:UpdateBanner(
      installedVersion:'0.1.9',busy:busy,
      minimumCheckInterval:Duration.zero,
      check:(_, {cancellation})async{checks++;return FakeVerifiedUpdate('0.2.0');},
      download:(_, {required installedVersion,cancellation,onProgress})async{downloads++;throw StateError('Unexpected download');},
    )));
    await tester.pumpWidget(view(false));await tester.pump();
    if(cassetteDropStoreBuild){
      expect(checks,0);expect(find.byKey(const Key('windows-update-banner')),findsNothing);
      expect(find.byKey(const Key('windows-update-download')),findsNothing);
      await tester.pumpWidget(view(true));await tester.pumpWidget(view(false));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();expect(checks,0);
    }else{
      expect(checks,1);expect(find.byKey(const Key('windows-update-banner')),findsOneWidget);
      expect(find.byKey(const Key('windows-update-download')),findsOneWidget);
    }
    expect(downloads,0);expect(tester.takeException(),isNull);
  });
  test('Store-specific low-level functions stop before HTTP or file sink can run',()async{
    if(!cassetteDropStoreBuild)return;
    var attempts=0,streamReads=0;
    final update=FakeVerifiedUpdate('0.2.0');
    Stream<List<int>> source()async*{streamReads++;yield [1];}
    await HttpOverrides.runZoned(()async{
      expect(await checkForWindowsUpdate('0.1.9'),isNull);
      await expectLater(downloadVerifiedWindowsUpdate(update,installedVersion:'0.1.9'),throwsA(isA<UpdateCheckException>()));
      await expectLater(storeVerifiedWindowsUpdateBytes(update.release,source()),throwsA(isA<UpdateCheckException>()));
    },createHttpClient:(_){attempts++;throw StateError('Unexpected network request');});
    expect(attempts,0);expect(streamReads,0);
  });
  testWidgets('Store actual Home does not mount updater even on Windows desktop',(tester)async{
    final controller=_HomeFixture();
    tester.view.devicePixelRatio=1;tester.view.physicalSize=const Size(1168,726);
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:cassetteTheme(Brightness.dark,cassetteDefaultAccent),home:app.Home(controllerOverride:controller)));
    await tester.pump(const Duration(milliseconds:300));
    expect(find.byType(UpdateBanner,skipOffstage:false),findsNothing);
    expect(find.textContaining('Microsoft Store manages updates',skipOffstage:false),findsOneWidget);
    expect(tester.takeException(),isNull);
  },skip:!cassetteDropStoreBuild||!Platform.isWindows);
}
