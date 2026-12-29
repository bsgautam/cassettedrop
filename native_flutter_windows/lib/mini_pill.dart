// Windows mini body: same engine, owning HWND and existing active transfer.
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'appearance.dart';
import 'cassette_deck.dart';

/// Narrow Windows method-channel contract. Native implementation must resolve
/// only its own HWND. Caller serializes operations and owns all transfer state.
abstract interface class MiniWindowApi {
  Future<bool> enter({bool reduceMotion=false});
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
  Future<bool> enter({bool reduceMotion=false}) => _invoke('enter', {'reduceMotion':reduceMotion});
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
    required this.receiving,required this.fraction,required this.speed,required this.finalizing,
    this.payloadMoving=true,this.verified=false,
  });
  final bool receiving,finalizing,payloadMoving,verified;
  final double fraction;
  final String speed;
  double get boundedFraction=>fraction.isFinite?fraction.clamp(0.0,1.0).toDouble():0.0;
  int get percent=>verified?100:(boundedFraction*100).floor().clamp(0,99).toInt();
  bool get spinning=>payloadMoving&&!finalizing&&!verified&&boundedFraction<1;
}

/// Actual Share cassette art, tightly cropped to native contour. No logo card,
/// extra progress bar, external padding, or backing rectangle.
class CassetteMiniPill extends StatelessWidget {
  const CassetteMiniPill({super.key,required this.transfer,required this.pinned,
    required this.onRestore,required this.onTogglePin,required this.onCancel,this.restoreMessage});
  final MiniTransferView? transfer;
  final bool pinned;
  final VoidCallback onRestore;
  final VoidCallback? onTogglePin,onCancel;
  final String? restoreMessage;

  @override Widget build(BuildContext context){
    final p=CassettePalette.of(context),t=transfer;
    final direction=t?.receiving==true?'Receiving':'Sending';
    final label=restoreMessage??(t==null?'Restoring…':t.verified?'Verified':t.finalizing?'Saving verified file…':t.boundedFraction>=1?'Finishing transfer…':direction);
    final speed=t!=null&&t.spinning?t.speed:null;
    return CallbackShortcuts(
      bindings:{const SingleActivator(LogicalKeyboardKey.escape):onRestore},
      child:Focus(autofocus:false,child:LayoutBuilder(builder:(context,box){
        final w=box.maxWidth,h=box.maxHeight;
        if(!w.isFinite||!h.isFinite||w<=0||h<=0)return const SizedBox.shrink();
        // Geometry is shared with the Share painter crop and native region:
        // 202x96 including stroke, corner radius 18.
        Widget place(double x,double y,double width,double height,Widget child)=>Positioned(
          left:w*x/202,top:h*y/96,width:w*width/202,height:h*height/96,child:child);
        Widget control(Key key,String tooltip,IconData icon,VoidCallback? action)=>IconButton(key:key,tooltip:tooltip,onPressed:action,
            padding:EdgeInsets.zero,constraints:const BoxConstraints(),iconSize:h*13/96,
            color:p.tapeInk,disabledColor:p.muted,
            icon:Icon(icon));
        return ClipRRect(
          borderRadius:BorderRadius.all(Radius.elliptical(w*18/202,h*18/96)),
          clipBehavior:Clip.antiAlias,
          child:Stack(fit:StackFit.expand,children:[
            CassetteDeck(key:const Key('mini-cassette-deck'),active:t?.spinning??false,percent:t?.percent,tight:true),
            Material(color:Colors.transparent,child:Stack(children:[
              place(12,2,24,21,control(const Key('mini-restore'),'Restore CassetteDrop (Escape)',Icons.open_in_full,onRestore)),
              place(40,3,112,19,Center(child:FittedBox(fit:BoxFit.scaleDown,child:Column(mainAxisSize:MainAxisSize.min,children:[
                Text(label,maxLines:1,style:TextStyle(color:p.tapeInk,fontSize:h*10/96,fontWeight:FontWeight.w700)),
                if(speed!=null)Text(speed,maxLines:1,style:TextStyle(color:p.tapeInk,fontSize:h*9/96)),
              ])))),
              if(onTogglePin!=null)place(153,2,22,21,control(const Key('mini-pin'),pinned?'Unpin from top':'Pin above windows',pinned?Icons.push_pin:Icons.push_pin_outlined,onTogglePin)),
              if(onCancel!=null&&t?.verified!=true)place(175,2,20,21,control(const Key('mini-cancel'),t?.finalizing==true?'Saving verified file':'Cancel transfer',Icons.close,t?.finalizing==true?null:onCancel)),
            ])),
          ]),
        );
      })),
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
  Future<bool> enter(String id,{bool reduceMotion=false})async{
    if(_disposed||phase!=MiniModePhase.normal)return false;
    final generation=++_generation;
    transferId=id;phase=MiniModePhase.entering;pinned=false;error=null;_restoreRequested=false;_restoreUserInitiated=false;_emit();
    bool ok=false;
    try{ok=await api.enter(reduceMotion:reduceMotion);}catch(_){}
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
