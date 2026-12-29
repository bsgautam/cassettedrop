// Windows mini body: same engine, owning HWND and existing active transfer.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Narrow Windows method-channel contract. Native implementation must resolve
/// only its own HWND. Caller serializes operations and owns all transfer state.
abstract interface class MiniWindowApi {
  Future<bool> enter();
  Future<bool> restore({required bool userInitiated});
  Future<bool> setPinned(bool pinned);
}

class WindowsMiniWindowApi implements MiniWindowApi {
  static const channel = MethodChannel('in.cassettedrop/mini_window');
  const WindowsMiniWindowApi();

  Future<bool> _invoke(String method, [Map<String, Object?>? args]) async {
    if (!Platform.isWindows) return false;
    try {
      return await channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> enter() => _invoke('enter');
  @override
  Future<bool> restore({required bool userInitiated}) =>
      _invoke('restore', {'userInitiated': userInitiated});
  @override
  Future<bool> setPinned(bool pinned) => _invoke('setPinned', {'pinned': pinned});
}

/// Derived view data only, not a new transfer or session. The caller maps
/// ActiveTransfer.direction/progress/speed/finalizing directly into this.
@immutable
class MiniTransferView {
  const MiniTransferView({
    required this.receiving,
    required this.fraction,
    required this.speed,
    required this.finalizing,
  });
  final bool receiving, finalizing;
  final double fraction;
  final String speed;
  double get boundedFraction => fraction.isFinite
      ? fraction.clamp(0.0, 1.0).toDouble() : 0.0;
  int get percent => (boundedFraction * 100).floor().clamp(0,99).toInt();
}

/// A compact pill for the existing HWND's mini body. No timers, no simulated
/// progress, no filename disclosure, no pointer interception outside the app,
/// no autofocus. Restore/Escape is always available; finalizing disables cancel.
class CassetteMiniPill extends StatelessWidget {
  const CassetteMiniPill({
    super.key,
    required this.transfer,
    required this.pinned,
    required this.onRestore,
    required this.onTogglePin,
    required this.onCancel,
    this.logo,
  });

  final MiniTransferView transfer;
  final bool pinned;
  final VoidCallback onRestore;
  final VoidCallback? onTogglePin;
  final VoidCallback? onCancel;
  final Widget? logo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final direction = transfer.receiving ? 'Receiving' : 'Sending';
    // At 100% bytes, verification or final peer acknowledgment may remain.
    final label = transfer.finalizing ? 'Saving verified file…' :
      transfer.boundedFraction >= 1 ? 'Finishing transfer…' :
      direction + ' · ' + transfer.percent.toString() + '%';
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onRestore},
      child: Focus(
        autofocus: false,
        child: Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: LayoutBuilder(builder:(context,box){
              final compact=box.maxHeight<66||MediaQuery.textScalerOf(context).scale(14)>18;
              return Row(
              children: [
                if(box.maxWidth>=272)SizedBox(
                  width: 28, height: 28,
                  child: ExcludeSemantics(child: logo ??
                    Image.asset('assets/cassette-logo.png', fit: BoxFit.contain)),
                ),
                if(box.maxWidth>=272)const SizedBox(width: 8),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge),
                    if (!transfer.finalizing&&!compact)
                      Text(transfer.speed, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 3),
                    LinearProgressIndicator(
                      key: const Key('mini-transfer-progress'),
                      value: transfer.boundedFraction.clamp(0.0,.99).toDouble(),
                      semanticsLabel: direction + ' file progress',
                      // Native progress-bar semantics use a numeric 0–100 value.
                      semanticsValue: transfer.percent.toString(),
                      minHeight: 3,
                    ),
                  ],
                )),
                IconButton(
                  key: const Key('mini-pin'),
                  tooltip: pinned ? 'Unpin from top' : 'Pin above windows',
                  icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
                  onPressed: onTogglePin,
                ),
                IconButton(
                  key: const Key('mini-restore'),
                  tooltip: 'Restore CassetteDrop (Escape)',
                  icon: const Icon(Icons.open_in_full),
                  onPressed: onRestore,
                ),
                if (onCancel != null)
                  IconButton(
                    key: const Key('mini-cancel'),
                    tooltip: transfer.finalizing ? 'Saving verified file' : 'Cancel transfer',
                    icon: const Icon(Icons.close),
                    onPressed: transfer.finalizing ? null : onCancel,
                  ),
              ],
            );}),
          ),
        ),
      ),
    );
  }
}


enum MiniModePhase{normal,entering,mini,restoring,recovery}

/// Serializes commands on the same native HWND. The transfer controller stays
/// authoritative; native window mode cannot start, replace or cancel a file.
class MiniModeSession extends ChangeNotifier{
  final MiniWindowApi api;
  MiniModeSession(this.api);
  MiniModePhase phase=MiniModePhase.normal;
  String? transferId;
  String? error;
  bool pinned=false,_pinBusy=false,_disposed=false,_restoreRequested=false,_restoreUserInitiated=false;
  int _generation=0;
  bool get pinBusy=>_pinBusy;
  bool get active=>phase!=MiniModePhase.normal;
  void _emit(){if(!_disposed)notifyListeners();}
  Future<bool> enter(String id)async{
    if(_disposed||phase!=MiniModePhase.normal)return false;
    final generation=++_generation;
    transferId=id;phase=MiniModePhase.entering;pinned=false;error=null;_restoreRequested=false;_restoreUserInitiated=false;_emit();
    bool ok=false;
    try{ok=await api.enter();}catch(_){}
    if(_disposed||generation!=_generation)return false;
    if(!ok){phase=MiniModePhase.normal;transferId=null;error='Mini Mode could not open. Retry from Share.';_emit();return false;}
    phase=MiniModePhase.mini;_emit();
    if(_restoreRequested)await restore(userInitiated:_restoreUserInitiated);
    return phase==MiniModePhase.mini;
  }
  void syncTransfer(String? id){
    if(_disposed||phase==MiniModePhase.normal||id==transferId)return;
    _restoreRequested=true;
    if(phase==MiniModePhase.mini&&!_pinBusy)unawaited(restore(userInitiated:false));
  }
  Future<bool> restore({required bool userInitiated})async{
    if(_disposed)return false;
    if(phase==MiniModePhase.normal)return true;
    if(phase==MiniModePhase.entering||_pinBusy){_restoreRequested=true;_restoreUserInitiated=_restoreUserInitiated||userInitiated;return false;}
    if(phase==MiniModePhase.restoring)return false;
    final gen=++_generation;phase=MiniModePhase.restoring;_emit();
    bool ok=false;
    try{ok=await api.restore(userInitiated:userInitiated);}catch(_){}
    if(_disposed||gen!=_generation)return false;
    if(ok){_normal();return true;}
    phase=MiniModePhase.recovery;error='Window restore could not be confirmed. Retry Restore.';_emit();return false;
  }
  Future<void> togglePin()async{
    if(_disposed||phase!=MiniModePhase.mini||_pinBusy)return;
    _pinBusy=true;final gen=_generation,want=!pinned;_emit();
    bool ok=false;try{ok=await api.setPinned(want);}catch(_){}
    if(_disposed||gen!=_generation)return;
    _pinBusy=false;
    if(ok)pinned=want;else error='Pin state could not be changed.';
    _emit();
    if(_restoreRequested)await restore(userInitiated:_restoreUserInitiated);
  }
  void _normal(){phase=MiniModePhase.normal;transferId=null;pinned=false;_pinBusy=false;_restoreRequested=false;_restoreUserInitiated=false;error=null;_emit();}
  void nativeRestored(){if(_disposed)return;_generation++;_normal();}
  void nativeRecoveryRequired(){if(_disposed)return;_generation++;_pinBusy=false;phase=MiniModePhase.recovery;error='Window recovery required. Retry Restore.';_emit();}
  @override void dispose(){_disposed=true;_generation++;super.dispose();}
}
