import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cassettedrop_native/update_banner.dart';
import 'package:cassettedrop_native/update_check.dart';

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

Widget shell(UpdateBanner child) => MaterialApp(home: Scaffold(body: Center(
  child: SizedBox(width: 680, child: child),
)));

Future<File> noDownload(VerifiedWindowsUpdate update, {
  required String installedVersion,
  UpdateCancellation? cancellation,
  void Function(int, int)? onProgress,
}) async => throw StateError('Unexpected download');

const bannerKey = Key('windows-update-banner');
const downloadKey = Key('windows-update-download');
const cancelKey = Key('windows-update-cancel');

void main() {
  testWidgets('absent manifest, offline, equal and older releases are quiet', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (final version in <String?>[null, '0.1.3', '0.1.2', 'error']) {
      var calls = 0;
      await tester.pumpWidget(shell(UpdateBanner(
        key: ValueKey(version),
        installedVersion: '0.1.3',
        check: (installed, {cancellation}) async {
          calls++;
          if (version == 'error') throw StateError('offline fixture');
          return version == null ? null : FakeVerifiedUpdate(version);
        },
        download: noDownload,
      )));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.byKey(bannerKey), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('newer release shown, no download until user chooses', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var checks = 0, downloads = 0;
    final update = FakeVerifiedUpdate('0.1.10');
    Future<VerifiedWindowsUpdate?> check(String _, {UpdateCancellation? cancellation}) async {
      checks++;
      return update;
    }
    Future<File> download(VerifiedWindowsUpdate _, {
      required String installedVersion,
      UpdateCancellation? cancellation,
      void Function(int, int)? onProgress,
    }) async {
      downloads++;
      expect(installedVersion, '0.1.3');
      return File('verified-test-setup.exe');
    }
    Widget view({bool busy = false}) => shell(UpdateBanner(
      installedVersion: '0.1.3', busy: busy, check: check, download: download,
    ));
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    expect(find.text('Update available v0.1.10'), findsOneWidget);
    expect(checks, 1);
    expect(downloads, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(checks, 1, reason: 'foreground check interval');
    await tester.pumpWidget(view(busy: true));
    await tester.pumpAndSettle();
    final disabled = tester.widget<TextButton>(find.byKey(downloadKey));
    expect(disabled.onPressed, isNull);
    expect(downloads, 0);
    await tester.pumpWidget(view());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(downloadKey));
    await tester.pumpAndSettle();
    expect(downloads, 1);
    expect(find.text('Verified update saved'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is SelectableText && w.data == 'verified-test-setup.exe'), findsOneWidget);
    expect(find.textContaining('run setup yourself'), findsOneWidget);
    expect(find.text('Copy path'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('explicit download displays actual progress and supports cancel', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final done = Completer<File>();
    UpdateCancellation? token;
    await tester.pumpWidget(shell(UpdateBanner(
      installedVersion: '0.1.3',
      check: (_, {cancellation}) async => FakeVerifiedUpdate('0.1.4'),
      download: (_, {required installedVersion, cancellation, onProgress}) {
        token = cancellation;
        onProgress?.call(50, 100);
        return done.future;
      },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(downloadKey));
    await tester.pump();
    expect(find.text('Downloading and verifying 50%'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byKey(const Key('windows-update-progress'))).value, 0.5);
    await tester.tap(find.byKey(cancelKey));
    await tester.pump();
    expect(token!.isCancelled, isTrue);
    expect(find.text('Cancelling…'), findsOneWidget);
    done.completeError(const UpdateCheckException('cancelled'));
    await tester.pumpAndSettle();
    expect(find.byKey(downloadKey), findsOneWidget);
    expect(find.textContaining('could not be downloaded'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('explicit download errors are safe and retryable', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(shell(UpdateBanner(
      installedVersion: '0.1.3',
      check: (_, {cancellation}) async => FakeVerifiedUpdate('0.1.4'),
      download: (_, {required installedVersion, cancellation, onProgress}) async =>
          throw StateError('private presigned URL fixture'),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(downloadKey));
    await tester.pumpAndSettle();
    expect(find.text('Update could not be downloaded or verified. Try again.'), findsOneWidget);
    expect(find.textContaining('private presigned'), findsNothing);
    expect(tester.widget<TextButton>(find.byKey(downloadKey)).onPressed, isNotNull);
  });

  testWidgets('busy transfer cancels pending updater download', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final done = Completer<File>();
    UpdateCancellation? token;
    Widget view(bool busy) => shell(UpdateBanner(
      installedVersion: '0.1.3', busy: busy,
      check: (_, {cancellation}) async => FakeVerifiedUpdate('0.1.4'),
      download: (_, {required installedVersion, cancellation, onProgress}) {
        token = cancellation;
        return done.future;
      },
    ));
    await tester.pumpWidget(view(false));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(downloadKey));
    await tester.pump();
    await tester.pumpWidget(view(true));
    await tester.pump();
    expect(token!.isCancelled, isTrue);
    done.completeError(const UpdateCheckException('cancelled'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(find.byKey(downloadKey)).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing cancels metadata check and ignores stale completion', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final done = Completer<VerifiedWindowsUpdate?>();
    UpdateCancellation? token;
    await tester.pumpWidget(shell(UpdateBanner(
      installedVersion: '0.1.3',
      check: (_, {cancellation}) { token = cancellation; return done.future; },
      download: noDownload,
    )));
    await tester.pump();
    expect(token, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(token!.isCancelled, isTrue);
    done.complete(FakeVerifiedUpdate('0.1.4'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
