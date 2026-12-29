import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'update_check.dart';
import 'store_build.dart';

typedef WindowsUpdateCheck = Future<VerifiedWindowsUpdate?> Function(
  String installedVersion, {UpdateCancellation? cancellation});
typedef WindowsUpdateDownload = Future<File> Function(
  VerifiedWindowsUpdate update, {
  required String installedVersion,
  UpdateCancellation? cancellation,
  void Function(int receivedBytes, int totalBytes)? onProgress,
});

/// Automatic checks fetch metadata only. A package download requires an
/// explicit button press. Never opens, extracts, executes or installs packages.
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({
    super.key,
    required this.installedVersion,
    this.busy = false,
    this.check = checkForWindowsUpdate,
    this.download = downloadVerifiedWindowsUpdate,
    this.minimumCheckInterval = const Duration(minutes: 30),
  });

  final String installedVersion;
  /// True while transferring or pairing; a transfer takes precedence.
  final bool busy;
  final WindowsUpdateCheck check;
  final WindowsUpdateDownload download;
  final Duration minimumCheckInterval;

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> with WidgetsBindingObserver {
  VerifiedWindowsUpdate? _available;
  UpdateCancellation? _checkCancellation, _downloadCancellation;
  DateTime? _lastCheck, _lastProgress;
  bool _checking = false, _downloading = false, _cancelling = false;
  int _received = 0;
  File? _saved;
  String? _error, _dismissedVersion;

  @override
  void initState() {
    super.initState();
    if(cassetteDropStoreBuild)return;
    WidgetsBinding.instance.addObserver(this);
    _scheduleCheck();
  }

  void _scheduleCheck() {
    if(cassetteDropStoreBuild)return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_maybeCheck());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!cassetteDropStoreBuild && state == AppLifecycleState.resumed && mounted) unawaited(_maybeCheck());
  }

  @override
  void didUpdateWidget(covariant UpdateBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if(cassetteDropStoreBuild)return;
    if (oldWidget.installedVersion != widget.installedVersion) {
      _checkCancellation?.cancel();
      _downloadCancellation?.cancel();
      _checkCancellation = null;
      _downloadCancellation = null;
      _checking = false;
      _downloading = false;
      _cancelling = false;
      _lastCheck = null;
      _available = null;
      _saved = null;
      _error = null;
      _dismissedVersion = null;
      _scheduleCheck();
    } else if (widget.busy && !oldWidget.busy) {
      if (_checking) {
        _checkCancellation?.cancel();
        _checkCancellation = null;
        _checking = false;
        _lastCheck = null;
      }
      if (_downloading && !_cancelling) _requestCancel();
    } else if (!widget.busy && oldWidget.busy) {
      _scheduleCheck();
    }
  }

  bool _newer(VerifiedWindowsUpdate update, String installed) {
    try {
      return UpdateVersion.parse(update.version).compareTo(UpdateVersion.parse(installed)) > 0;
    } on UpdateCheckException { return false; }
  }

  Future<void> _maybeCheck() async {
    if(cassetteDropStoreBuild)return;
    if (!mounted || widget.busy || _checking || _downloading) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final now = DateTime.now();
    if (_lastCheck != null && now.difference(_lastCheck!) < widget.minimumCheckInterval) return;
    _lastCheck = now;
    _checking = true;
    final token = UpdateCancellation();
    _checkCancellation = token;
    final installed = widget.installedVersion;
    try {
      final update = await widget.check(installed, cancellation: token);
      if (!mounted || token.isCancelled || !identical(_checkCancellation, token) ||
          installed != widget.installedVersion) return;
      final candidate = update != null && _newer(update, installed) ? update : null;
      setState(() {
        if (candidate?.version != _available?.version) {
          _saved = null;
          _error = null;
        }
        _available = candidate;
      });
    } catch (_) {
      // Absent manifest/offline is quiet; hide unconfirmed availability.
      if (mounted && !token.isCancelled && identical(_checkCancellation, token)) {
        setState(() { _available = null; });
      }
    } finally {
      if (identical(_checkCancellation, token)) {
        _checkCancellation = null;
        _checking = false;
      }
    }
  }

  Future<void> _startDownload() async {
    if(cassetteDropStoreBuild)return;
    final update = _available;
    if (!mounted || widget.busy || _downloading || update == null ||
        !_newer(update, widget.installedVersion)) return;
    if (_checking) {
      _checkCancellation?.cancel();
      _checkCancellation = null;
      _checking = false;
    }
    final token = UpdateCancellation();
    _downloadCancellation = token;
    final installed = widget.installedVersion;
    setState(() {
      _downloading = true;
      _cancelling = false;
      _saved = null;
      _received = 0;
      _lastProgress = null;
      _error = null;
    });
    try {
      final file = await widget.download(
        update,
        installedVersion: installed,
        cancellation: token,
        onProgress: (received, total) {
          if (!mounted || token.isCancelled || !identical(_downloadCancellation, token)) return;
          if (total != update.sizeBytes || received < _received || received < 0 || received > total) return;
          final now = DateTime.now();
          if (_lastProgress != null && received != total &&
              now.difference(_lastProgress!) < const Duration(milliseconds: 100)) return;
          _lastProgress = now;
          setState(() { _received = received; });
        },
      );
      if (!mounted || token.isCancelled || !identical(_downloadCancellation, token) ||
          widget.installedVersion != installed) return;
      setState(() { _saved = file; _received = update.sizeBytes; });
    } catch (_) {
      if (mounted && !token.isCancelled && identical(_downloadCancellation, token)) {
        // Avoid displaying raw errors containing signed URLs or local details.
        setState(() { _error = 'Update could not be downloaded or verified. Try again.'; });
      }
    } finally {
      if (mounted && identical(_downloadCancellation, token)) {
        _downloadCancellation = null;
        setState(() { _downloading = false; _cancelling = false; });
      }
    }
  }

  void _requestCancel() {
    final token = _downloadCancellation;
    if (token == null || token.isCancelled) return;
    setState(() { _cancelling = true; });
    token.cancel();
  }

  Future<void> _copySavedPath() async {
    final file = _saved;
    if (file == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: file.path));
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Verified update path copied.')),
        );
      }
    } catch (_) {
      // Path still selectable if the clipboard is unavailable.
    }
  }

  @override
  void dispose() {
    if(!cassetteDropStoreBuild)WidgetsBinding.instance.removeObserver(this);
    _checkCancellation?.cancel();
    _downloadCancellation?.cancel();
    _checkCancellation = null;
    _downloadCancellation = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if(cassetteDropStoreBuild)return const SizedBox.shrink();
    final update = _available;
    if (update == null || !_newer(update, widget.installedVersion) ||
        _dismissedVersion == update.version) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    final progress = update.sizeBytes > 0
        ? (_received / update.sizeBytes).clamp(0.0, 1.0).toDouble() : 0.0;
    final packageLabel = update.isInstaller ? 'setup' : 'setup ZIP';
    final canDownload = !widget.busy && !_downloading && _saved == null;
    return Material(
      key: const Key('windows-update-banner'),
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.system_update_alt, size: 19, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  _saved != null ? 'Verified update saved' : 'Update available v' + update.version,
                  style: Theme.of(context).textTheme.labelLarge,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                )),
                if (_downloading)
                  TextButton(
                    key: const Key('windows-update-cancel'),
                    onPressed: _cancelling ? null : _requestCancel,
                    child: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
                  )
                else if (_saved != null)
                  TextButton(
                    key: const Key('windows-update-copy'),
                    onPressed: _copySavedPath,
                    child: const Text('Copy path'),
                  )
                else
                  TextButton(
                    key: const Key('windows-update-download'),
                    onPressed: canDownload ? () { unawaited(_startDownload()); } : null,
                    child: Text('Download ' + packageLabel),
                  ),
                if (!_downloading)
                  IconButton(
                    tooltip: 'Dismiss update notice',
                    key: const Key('windows-update-dismiss'),
                    visualDensity: VisualDensity.compact,
                    iconSize: 17,
                    onPressed: () { setState(() { _dismissedVersion = update.version; }); },
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            if (_downloading) ...[
              LinearProgressIndicator(key: const Key('windows-update-progress'), value: progress),
              const SizedBox(height: 4),
              Text(_cancelling ? 'Cancelling download' :
                'Downloading and verifying ' + (progress * 100).round().toString() + '%',
                style: Theme.of(context).textTheme.bodySmall),
            ] else if (_saved != null) ...[
              SelectableText(_saved!.path, maxLines: 2, style: Theme.of(context).textTheme.bodySmall),
              Text(
                update.isInstaller
                    ? 'Open the saved folder in File Explorer and run setup yourself. Unsigned preview; SmartScreen may warn.'
                    : 'Open the saved folder in File Explorer, extract the ZIP, then run setup yourself. SmartScreen may warn.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ] else if (_error != null) ...[
              Text(_error!, style: TextStyle(color: colors.error, fontSize: 12)),
            ] else if (widget.busy) ...[
              Text('Finish the current transfer before downloading.', style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}
