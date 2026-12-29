import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cassettedrop_native/update_check.dart';

Map<String, dynamic> manifest({List<int> bytes = const [1, 2, 3]}) => {
  'schema': 1,
  'channel': windowsUpdateChannel,
  'platform': windowsUpdatePlatform,
  'version': '0.1.10',
  'tag': 'native-windows-preview-v0.1.10',
  'asset': windowsUpdateAsset,
  'url': 'https://github.com/bsgautam/cassettedrop/releases/download/native-windows-preview-v0.1.10/$windowsUpdateAsset',
  'sha256': sha256.convert(bytes).toString(),
  'size': bytes.length,
};
WindowsReleaseManifest parse(Map<String, dynamic> m) =>
    WindowsReleaseManifest.parse(jsonEncode(m));

Map<String, dynamic> github(WindowsReleaseManifest release) => {
  'tag_name': release.tag,
  'draft': false,
  'prerelease': true,
  'published_at': '2026-12-29T12:00:00Z',
  'html_url': release.releaseNotesUri.toString(),
  'assets': [
    {
      'name': release.assetName,
      'state': 'uploaded',
      'browser_download_url': release.assetUri.toString(),
      'size': release.sizeBytes,
      'digest': 'sha256:' + release.sha256Hex,
    }
  ],
};
Matcher get updateError => throwsA(isA<UpdateCheckException>());

void main() {
  test('canonical semantic versions compare numerically; no downgrade/equal', () {
    final release = parse(manifest());
    expect(release.isNewerThan('0.1.9'), isTrue);
    expect(release.isNewerThan('0.1.10'), isFalse);
    expect(release.isNewerThan('0.2.0'), isFalse);
    expect(release.isNewerThan('1.0.0'), isFalse);
    for (final invalid in ['01.1.2','1.2','1.2.3-pre','1.2.3+4','1.2.3\n',' 1.2.3','-1.2.3','1000000.2.3']) {
      expect(() => UpdateVersion.parse(invalid), updateError, reason: invalid);
    }
  });

  test('combined and Windows-only canonical tags are accepted', () {
    final m = manifest();
    final r = parse(m);
    expect(r.version.toString(), '0.1.10');
    expect(r.metadataUri.toString(), 'https://api.github.com/repos/bsgautam/cassettedrop/releases/tags/native-windows-preview-v0.1.10');
    m['tag'] = 'native-preview-v0.1.10';
    m['url'] = 'https://github.com/bsgautam/cassettedrop/releases/download/native-preview-v0.1.10/$windowsUpdateAsset';
    expect(parse(m).tag, 'native-preview-v0.1.10');
  });

  test('exact direct Windows installer asset is supported, not an arbitrary executable', () {
    final m = manifest();
    m['asset'] = windowsUpdateInstallerAsset;
    m['url'] = 'https://github.com/bsgautam/cassettedrop/releases/download/native-windows-preview-v0.1.10/$windowsUpdateInstallerAsset';
    final release = parse(m);
    expect(release.assetName, windowsUpdateInstallerAsset);
    expect(() => validateWindowsGitHubMetadata(release, jsonEncode(github(release))), returnsNormally);
    expect(() => parse({...m, 'asset': 'SomeOther.exe'}), updateError);
  });

  test('rejects malformed, unknown, wrong-platform, unbounded manifests', () {
    for (final mutation in <Map<String, dynamic>>[
      {'schema': '1'}, {'schema': 1.0}, {'schema': 2},
      {'channel': 'stable'}, {'platform': 'android-arm64'},
      {'unexpected': true}, {'version': '0.1.11'},
      {'asset': '../Setup.zip'}, {'tag': 'native-windows-preview-v0.1.9'},
      {'sha256': 'A' * 64}, {'sha256': '0' * 63}, {'sha256': '0' * 64 + '\n'},
      {'size': 0}, {'size': 1.5}, {'size': windowsUpdateMaxBytes + 1},
      {'url': 'http://github.com/bsgautam/cassettedrop/releases/download/native-windows-preview-v0.1.10/$windowsUpdateAsset'},
      {'url': 'https://github.com.evil.example/file.zip'},
      {'url': 'https://github.com@evil.example/file.zip'},
      {'url': 'https://github.com/bsgautam/other/releases/download/native-windows-preview-v0.1.10/$windowsUpdateAsset'},
      {'url': 'https://github.com/bsgautam/cassettedrop/releases/download/native-windows-preview-v0.1.10/$windowsUpdateAsset?extra=1'},
    ]) {
      expect(() => parse({...manifest(), ...mutation}), updateError, reason: mutation.toString());
    }
    final m = manifest()..remove('size');
    expect(() => parse(m), updateError);
    expect(() => WindowsReleaseManifest.parse('{invalid'), updateError);
    expect(() => WindowsReleaseManifest.parse(' ' * (32 * 1024 + 1)), updateError);
  });

  test('GitHub metadata independently authenticates exact asset fields', () {
    final r = parse(manifest());
    final m = github(r);
    expect(() => validateWindowsGitHubMetadata(r, jsonEncode(m)), returnsNormally);
    for (final change in [
      {'draft': true}, {'prerelease': false}, {'tag_name': 'different'}, {'published_at': null},
      {'html_url': 'https://github.com/other/repo/releases/tag/v1'},
      {'assets': []},
    ]) {
      expect(() => validateWindowsGitHubMetadata(r, jsonEncode({...m, ...change})), updateError);
    }
    for (final change in [
      {'digest': null}, {'digest': 'sha256:' + '0' * 64},
      {'size': 4}, {'name': 'different.zip'}, {'state': 'new'},
      {'browser_download_url': 'https://evil.example/file.zip'},
    ]) {
      final a = Map<String, dynamic>.from((m['assets'] as List).single as Map);
      expect(() => validateWindowsGitHubMetadata(r, jsonEncode({...m, 'assets': [{...a, ...change}]})), updateError);
    }
    final a = (m['assets'] as List).single;
    expect(() => validateWindowsGitHubMetadata(r, jsonEncode({...m, 'assets': [a, a]})), updateError);
  });

  test('only GitHub release asset CDN redirect is allowed', () {
    expect(isAllowedWindowsAssetRedirect(Uri.parse('https://release-assets.githubusercontent.com/github-production-release-asset-2e65be/123/token?signature=fixture')), isTrue);
    expect(isAllowedWindowsAssetRedirect(Uri.parse('https://release-assets.githubusercontent.com/github-production-release-asset/123/token')), isTrue);
    for (final bad in [
      'http://release-assets.githubusercontent.com/github-production-release-asset/1',
      'https://release-assets.githubusercontent.com.evil.example/github-production-release-asset/1',
      'https://evil.example/github-production-release-asset/1',
      'https://release-assets.githubusercontent.com:8443/github-production-release-asset/1',
      'https://user@release-assets.githubusercontent.com/github-production-release-asset/1',
      'https://release-assets.githubusercontent.com/github-production-release-asset/1#fragment',
      'https://release-assets.githubusercontent.com/arbitrary/path',
      '/github-production-release-asset/1'
    ]) {
      expect(isAllowedWindowsAssetRedirect(Uri.parse(bad)), isFalse, reason: bad);
    }
  });

  test('stream integrity and progress; unique exclusive downloads', () async {
    final r = parse(manifest());
    final progress = <int>[];
    final a = await storeVerifiedWindowsUpdateBytes(r, Stream.fromIterable([[1], [2, 3]]),
        onProgress: (received, total) { expect(total, 3); progress.add(received); });
    File? b;
    try {
      expect(await a.readAsBytes(), [1, 2, 3]);
      expect(progress, [1, 3]);
      b = await storeVerifiedWindowsUpdateBytes(r, Stream.value([1, 2, 3]));
      expect(a.path, isNot(b.path));
      expect(a.path.endsWith(windowsUpdateAsset), isTrue);
      expect(await a.readAsBytes(), [1, 2, 3]);
    } finally {
      await a.delete(); await a.parent.delete();
      if (b != null) { await b.delete(); await b.parent.delete(); }
    }
  });

  test('rejects truncated, oversize, corrupted, interrupted package', () async {
    final r = parse(manifest());
    for (final bytes in [[1, 2], [1, 2, 3, 4], [1, 2, 4]]) {
      await expectLater(storeVerifiedWindowsUpdateBytes(r, Stream.value(bytes)), updateError);
    }
    await expectLater(storeVerifiedWindowsUpdateBytes(r, Stream<List<int>>.error(StateError('fixture disconnect'))), throwsA(isA<StateError>()));
  });

  test('explicit cancellation before and during streaming', () async {
    final r = parse(manifest());
    final before = UpdateCancellation()..cancel();
    expect(before.isCancelled, isTrue);
    await expectLater(storeVerifiedWindowsUpdateBytes(r, Stream.value([1, 2, 3]), cancellation: before), updateError);
    final during = UpdateCancellation();
    await expectLater(storeVerifiedWindowsUpdateBytes(r, Stream.fromIterable([[1], [2, 3]]),
      cancellation: during, onProgress: (received, total) => during.cancel()), updateError);
    during.cancel();
  });
}
