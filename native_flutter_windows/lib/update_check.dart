import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'store_build.dart';

/// HTTPS publisher manifest and GitHub metadata are independently fetched.
/// These integrity checks are not an OS code signature. Never executes packages.
class UpdateCheckException implements Exception {
  final String message;
  const UpdateCheckException(this.message);
  @override
  String toString() => message;
}

const windowsUpdateManifestUrl = 'https://cassettedrop.vercel.app/releases/native.json';
const windowsUpdateChannel = 'native-preview';
const windowsUpdatePlatform = 'windows-x64';
const windowsUpdateAsset = 'CassetteDrop-Native-Windows-x64-Setup.zip';
const windowsUpdateInstallerAsset = 'CassetteDrop-Native-Setup.exe';
const windowsUpdateMaxBytes = 512 * 1024 * 1024;

final _versionPattern = RegExp(r'^(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})$');
final _digestPattern = RegExp(r'^[a-f0-9]{64}$');

class UpdateVersion implements Comparable<UpdateVersion> {
  final int major, minor, patch;
  const UpdateVersion._(this.major, this.minor, this.patch);
  factory UpdateVersion.parse(String input) {
    final match = _versionPattern.firstMatch(input);
    if (match == null || match.group(0) != input) {
      throw const UpdateCheckException('Invalid update version.');
    }
    return UpdateVersion._(int.parse(match.group(1)!), int.parse(match.group(2)!), int.parse(match.group(3)!));
  }
  @override
  int compareTo(UpdateVersion other) {
    final a = major.compareTo(other.major);
    if (a != 0) return a;
    final b = minor.compareTo(other.minor);
    if (b != 0) return b;
    return patch.compareTo(other.patch);
  }
  @override
  String toString() => '$major.$minor.$patch';
}

/// Exact schema v1 and Windows-preview channel; URL/tag derived from version.
class WindowsReleaseManifest {
  final UpdateVersion version;
  final String tag;
  final String assetName;
  final Uri assetUri;
  final String sha256Hex;
  final int sizeBytes;
  const WindowsReleaseManifest._(this.version, this.tag, this.assetName, this.assetUri, this.sha256Hex, this.sizeBytes);

  factory WindowsReleaseManifest.parse(String json) {
    if (json.length > 32 * 1024) {
      throw const UpdateCheckException('Update manifest is too large.');
    }
    final dynamic decoded;
    try { decoded = jsonDecode(json); }
    on FormatException { throw const UpdateCheckException('Invalid update manifest.'); }
    const keys = {'schema', 'channel', 'platform', 'version', 'tag', 'asset', 'url', 'sha256', 'size'};
    if (decoded is! Map<String, dynamic> ||
        decoded.length != keys.length ||
        !decoded.keys.toSet().containsAll(keys) ||
        decoded['schema'] is! int || decoded['schema'] != 1 ||
        decoded['channel'] != windowsUpdateChannel ||
        decoded['platform'] != windowsUpdatePlatform ||
        (decoded['asset'] != windowsUpdateAsset && decoded['asset'] != windowsUpdateInstallerAsset) ||
        decoded['version'] is! String ||
        decoded['tag'] is! String ||
        decoded['url'] is! String ||
        decoded['sha256'] is! String ||
        decoded['size'] is! int) {
      throw const UpdateCheckException('Unsupported update manifest.');
    }
    final v = UpdateVersion.parse(decoded['version'] as String);
    final tag = decoded['tag'] as String;
    if (tag != 'native-windows-preview-v$v' && tag != 'native-preview-v$v') {
      throw const UpdateCheckException('Update tag does not match its version.');
    }
    final assetName = decoded['asset'] as String;
    final expected = 'https://github.com/bsgautam/cassettedrop/releases/download/$tag/$assetName';
    if (decoded['url'] != expected) {
      throw const UpdateCheckException('Unexpected update asset location.');
    }
    final hash = decoded['sha256'] as String;
    final size = decoded['size'] as int;
    if (!_digestPattern.hasMatch(hash) || hash.length != 64 || size <= 0 || size > windowsUpdateMaxBytes) {
      throw const UpdateCheckException('Invalid update package digest or size.');
    }
    return WindowsReleaseManifest._(v, tag, assetName, Uri.parse(expected), hash, size);
  }

  bool isNewerThan(String installedVersion) => version.compareTo(UpdateVersion.parse(installedVersion)) > 0;
  Uri get metadataUri => Uri.https('api.github.com', '/repos/bsgautam/cassettedrop/releases/tags/$tag');
  Uri get releaseNotesUri => Uri.parse('https://github.com/bsgautam/cassettedrop/releases/tag/$tag');
}

/// Match GitHub's independently fetched public asset metadata, failing closed
/// on absent digest, duplicates, or mismatches.
void validateWindowsGitHubMetadata(WindowsReleaseManifest release, String metadataJson) {
  if (metadataJson.length > 1024 * 1024) {
    throw const UpdateCheckException('Release metadata is too large.');
  }
  final dynamic parsed;
  try { parsed = jsonDecode(metadataJson); }
  on FormatException { throw const UpdateCheckException('Invalid GitHub release metadata.'); }
  if (parsed is! Map<String, dynamic> ||
      parsed['tag_name'] != release.tag || parsed['draft'] != false || parsed['prerelease'] != true ||
      parsed['published_at'] is! String || (parsed['published_at'] as String).isEmpty ||
      parsed['html_url'] != release.releaseNotesUri.toString() || parsed['assets'] is! List<dynamic>) {
    throw const UpdateCheckException('Release metadata did not match the update.');
  }
  final matching = (parsed['assets'] as List<dynamic>)
      .whereType<Map<String, dynamic>>()
      .where((asset) => asset['name'] == release.assetName).toList(growable: false);
  if (matching.length != 1) {
    throw const UpdateCheckException('Update release asset is missing or ambiguous.');
  }
  final asset = matching.single;
  if (asset['state'] != 'uploaded' ||
      asset['browser_download_url'] != release.assetUri.toString() ||
      asset['size'] is! int || asset['size'] != release.sizeBytes ||
      asset['digest'] != 'sha256:' + release.sha256Hex) {
    throw const UpdateCheckException('Update release asset verification failed.');
  }
}

/// One narrowly scoped, HTTPS GitHub browser-download CDN hop; no other hops.
bool isAllowedWindowsAssetRedirect(Uri uri) =>
    uri.isAbsolute && uri.scheme == 'https' &&
    uri.host == 'release-assets.githubusercontent.com' && uri.port == 443 &&
    uri.userInfo.isEmpty && !uri.hasFragment &&
    RegExp(r'^/github-production-release-asset(?:-[a-z0-9]+)?/').hasMatch(uri.path);

class UpdateCancellation {
  bool _cancelled = false;
  final Set<void Function()> _listeners = {};
  bool get isCancelled => _cancelled;
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final callback in List<void Function()>.of(_listeners)) { callback(); }
    _listeners.clear();
  }
  void _check() {
    if (_cancelled) throw const UpdateCheckException('Update cancelled.');
  }
  void _add(void Function() callback) {
    if (_cancelled) { callback(); } else { _listeners.add(callback); }
  }
  void _remove(void Function() callback) => _listeners.remove(callback);
}

class VerifiedWindowsUpdate {
  final WindowsReleaseManifest release;
  const VerifiedWindowsUpdate._(this.release);
  String get version => release.version.toString();
  int get sizeBytes => release.sizeBytes;
  String get assetName => release.assetName;
  bool get isInstaller => release.assetName == windowsUpdateInstallerAsset;
  Uri get releaseNotesUri => release.releaseNotesUri;
}

/// Read-only update check. Current/older versions never produce an update.
Future<VerifiedWindowsUpdate?> checkForWindowsUpdate(
  String installedVersion, {UpdateCancellation? cancellation}
) async {
  if(cassetteDropStoreBuild)return null;
  if (!Platform.isWindows) throw const UpdateCheckException('Windows updates are not supported on this platform.');
  final current = UpdateVersion.parse(installedVersion);
  return _withSession(const Duration(seconds: 45), cancellation, (session) async {
    final manifestJson = await session.readJson(Uri.parse(windowsUpdateManifestUrl), limit: 32 * 1024);
    final release = WindowsReleaseManifest.parse(manifestJson);
    if (release.version.compareTo(current) <= 0) return null;
    await _verifyMetadata(session, release);
    session.check();
    return VerifiedWindowsUpdate._(release);
  });
}

/// Explicitly user-triggered download only. Returns a verified package (EXE or ZIP), never
/// extracts, executes, installs or overwrites anything. Rechecks GitHub metadata.
Future<File> downloadVerifiedWindowsUpdate(
  VerifiedWindowsUpdate update, {
  required String installedVersion,
  UpdateCancellation? cancellation,
  void Function(int receivedBytes, int totalBytes)? onProgress,
}) async {
  if(cassetteDropStoreBuild)throw const UpdateCheckException('Microsoft Store manages updates.');
  if (!Platform.isWindows) throw const UpdateCheckException('Windows updates are not supported on this platform.');
  final release = update.release;
  if (!release.isNewerThan(installedVersion)) {
    throw const UpdateCheckException('No newer Windows update is available.');
  }
  return _withSession(const Duration(minutes: 20), cancellation, (session) async {
    await _verifyMetadata(session, release);
    final response = await session.get(release.assetUri);
    HttpClientResponse body = response;
    if (const [301, 302, 303, 307, 308].contains(response.statusCode)) {
      final locations = response.headers[HttpHeaders.locationHeader];
      if (locations == null || locations.length != 1) {
        throw const UpdateCheckException('Unexpected update download redirect.');
      }
      final uri = Uri.tryParse(locations.single);
      if (uri == null || !isAllowedWindowsAssetRedirect(uri)) {
        throw const UpdateCheckException('Unexpected update download redirect.');
      }
      await response.take(1).drain<void>().timeout(const Duration(seconds: 10));
      body = await session.get(uri);
    }
    if (body.statusCode != HttpStatus.ok ||
        (body.contentLength >= 0 && body.contentLength != release.sizeBytes)) {
      throw const UpdateCheckException('Update download response is invalid.');
    }
    _rejectEncodedBody(body);
    return storeVerifiedWindowsUpdateBytes(release, body, cancellation: cancellation,
        checkOperation: session.check, onProgress: onProgress);
  });
}

Future<void> _verifyMetadata(_UpdateSession session, WindowsReleaseManifest release) async {
  final metadata = await session.readJson(release.metadataUri, limit: 1024 * 1024, github: true);
  validateWindowsGitHubMetadata(release, metadata);
}

/// Pure streaming-integrity sink. This alone is not publisher authentication.
/// The actual downloader first verifies trusted manifest and GitHub metadata.
Future<File> storeVerifiedWindowsUpdateBytes(
  WindowsReleaseManifest release, Stream<List<int>> bytes, {
  UpdateCancellation? cancellation,
  void Function()? checkOperation,
  void Function(int receivedBytes, int totalBytes)? onProgress,
}) async {
  if(cassetteDropStoreBuild)throw const UpdateCheckException('Microsoft Store manages updates.');
  void check() { cancellation?._check(); checkOperation?.call(); }
  check();
  final directory = await Directory.systemTemp.createTemp('cassettedrop-update-');
  final file = File(directory.path + Platform.pathSeparator + release.assetName);
  RandomAccessFile? output;
  var successful = false;
  try {
    check();
    await file.create(exclusive: true);
    output = await file.open(mode: FileMode.writeOnly);
    final collector = _DigestCollector();
    final hasher = sha256.startChunkedConversion(collector);
    var received = 0;
    await for (final chunk in bytes.timeout(const Duration(seconds: 30))) {
      check();
      if (chunk.length > release.sizeBytes - received) {
        throw const UpdateCheckException('Update package exceeds expected size.');
      }
      hasher.add(chunk);
      await output.writeFrom(chunk);
      received += chunk.length;
      onProgress?.call(received, release.sizeBytes);
    }
    check();
    hasher.close();
    if (received != release.sizeBytes || collector.digest?.toString() != release.sha256Hex) {
      throw const UpdateCheckException('Update package integrity check failed.');
    }
    await output.flush();
    await output.close();
    output = null;
    check();
    successful = true;
    return file;
  } finally {
    if (output != null) { try { await output.close(); } catch (_) {} }
    if (!successful) {
      // Only remove the new temporary file and its unique directory.
      try { if (await file.exists()) await file.delete(); } catch (_) {}
      try { await directory.delete(); } catch (_) {}
    }
  }
}

class _DigestCollector implements Sink<Digest> {
  Digest? digest;
  @override
  void add(Digest value) => digest = value;
  @override
  void close() {}
}

void _rejectEncodedBody(HttpClientResponse response) {
  final encoding = response.headers[HttpHeaders.contentEncodingHeader];
  if (encoding != null && (encoding.length != 1 || encoding.single.toLowerCase() != 'identity')) {
    throw const UpdateCheckException('Encoded update response is unsupported.');
  }
}

class _UpdateSession {
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 15)
    ..autoUncompress = false;
  final UpdateCancellation? _cancellation;
  late final Timer _timer;
  late final void Function() _cancelListener;
  bool _timedOut = false;
  _UpdateSession(Duration duration, this._cancellation) {
    _cancelListener = () => _client.close(force: true);
    _cancellation?._add(_cancelListener);
    _timer = Timer(duration, () { _timedOut = true; _client.close(force: true); });
  }
  void check() {
    _cancellation?._check();
    if (_timedOut) throw const UpdateCheckException('Update request timed out.');
  }

  Future<HttpClientResponse> get(Uri uri, {bool github = false}) async {
    check();
    final request = await _client.getUrl(uri).timeout(const Duration(seconds: 15));
    check();
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    request.headers.set(HttpHeaders.userAgentHeader, 'CassetteDrop-Windows-Updater/1');
    if (github) {
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      request.headers.set('X-GitHub-Api-Version', '2022-11-28');
    }
    final response = await request.close().timeout(const Duration(seconds: 20));
    check();
    return response;
  }

  Future<String> readJson(Uri uri, {required int limit, bool github = false}) async {
    final response = await get(uri, github: github);
    if (response.statusCode != HttpStatus.ok ||
        response.headers.contentType?.mimeType != 'application/json' ||
        response.contentLength > limit) {
      throw const UpdateCheckException('Update information is unavailable.');
    }
    _rejectEncodedBody(response);
    final buffer = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 15))) {
      check();
      if (chunk.length > limit - buffer.length) {
        throw const UpdateCheckException('Update information exceeds its size limit.');
      }
      buffer.addAll(chunk);
    }
    check();
    try { return utf8.decode(buffer); }
    on FormatException { throw const UpdateCheckException('Invalid update information encoding.'); }
  }

  void close() {
    _timer.cancel();
    _cancellation?._remove(_cancelListener);
    _client.close(force: true);
  }
}

Future<T> _withSession<T>(Duration duration, UpdateCancellation? cancellation,
    Future<T> Function(_UpdateSession) work) async {
  cancellation?._check();
  final session = _UpdateSession(duration, cancellation);
  try {
    return await work(session);
  } catch (error) {
    session.check();
    if (error is UpdateCheckException) rethrow;
    if (error is TimeoutException) throw const UpdateCheckException('Update request timed out.');
    // Do not expose presigned URLs, local paths or HTTP exception details.
    throw const UpdateCheckException('Update could not be verified. Try again later.');
  } finally {
    session.close();
  }
}
