// Review-only native entry point. Never used for production packaging.
// Simulated byte fraction solely for reviewing actual cassette artwork and
// actual runner-owned HWND contour; not an end-to-end file transfer.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'appearance.dart';
import 'mini_pill.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final ready=Platform.environment['CASSETTEDROP_MINI_VISUAL_READY'];
  if(!Platform.isWindows||ready==null||ready.isEmpty){exit(2);}
  runApp(MaterialApp(debugShowCheckedModeBanner:false,
    theme:cassetteTheme(Brightness.dark,cassetteDefaultAccent),
    home:_VisualFixture(readyPath:ready)));
}
class _VisualFixture extends StatefulWidget{
  final String readyPath;
  const _VisualFixture({required this.readyPath});
  @override State<_VisualFixture> createState()=>_VisualFixtureState();
}
class _VisualFixtureState extends State<_VisualFixture>{
  final api=const WindowsMiniWindowApi();
  Timer? _timeout;
  final _nativeEvents=<String>[];
  static const _allowedNativeEvents={'review_enter_immediate','review_enter_pending','review_enter_started','review_position_ready','review_position_start','review_region_ready','review_region_start','review_reply_end','review_reply_start','review_rollback','review_snapshot_ready','review_snapshot_start','review_start_dispatch','review_start_queued','review_style_ready','review_style_start','review_tick_failed','review_tick_pending','review_tick_settled','review_tick_started','review_timer_armed','review_timer_failed','review_verify_ready'};
  @override void initState(){super.initState();
    WindowsMiniWindowApi.channel.setMethodCallHandler((call)async{
      if(_allowedNativeEvents.contains(call.method)&&_nativeEvents.length<128){
        _nativeEvents.add(call.method);
        try{File('${widget.readyPath}.native-stage').writeAsStringSync(_nativeEvents.join('\n'),flush:true);}catch(_){}
      }
      return null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_)async{
    // Native first-frame show and foreground activation occur outside Dart's
    // first post-frame callback. The CI harness verifies this runner-owned
    // HWND is visible/non-iconic and explicitly foregrounded before allowing
    // entry; never weaken the production native visibility/focus gate.
    final waiting=File('${widget.readyPath}.waiting'),go=File('${widget.readyPath}.go'),stage=File('${widget.readyPath}.stage');
    await waiting.writeAsString('MINI_VISUAL_FIXTURE_WAITING',flush:true);
    final clock=Stopwatch()..start();
    while(!await go.exists()&&clock.elapsed< const Duration(seconds:60)){await Future<void>.delayed(const Duration(milliseconds:100));if(!mounted)exit(4);}
    if(!await go.exists()){await stage.writeAsString('harness_foreground_timeout',flush:true);exit(5);}
    await stage.writeAsString('go_seen',flush:true);
    await stage.writeAsString('native_enter_requested',flush:true);
    bool entered;
    try{entered=await api.enter().timeout(const Duration(seconds:6));}
    on TimeoutException{await stage.writeAsString('native_enter_timeout',flush:true);exit(7);}
    if(!entered){await stage.writeAsString('native_enter_failed',flush:true);exit(3);}
    await stage.writeAsString('native_enter_settled',flush:true);
    // Wait one rendered frame at the native size before reporting readiness.
    try{await WidgetsBinding.instance.endOfFrame.timeout(const Duration(seconds:4));}on TimeoutException{await stage.writeAsString('render_frame_timeout',flush:true);try{await api.restore(userInitiated:false).timeout(const Duration(seconds:2));}catch(_){}exit(6);}
    await stage.writeAsString('render_frame_observed',flush:true);
    await Future<void>.delayed(const Duration(milliseconds:400));
    if(!mounted)exit(4);
    await File(widget.readyPath).writeAsString('MINI_VISUAL_FIXTURE_READY',flush:true);
    await stage.writeAsString('render_ready',flush:true);
    _timeout=Timer(const Duration(seconds:30),()async{await api.restore(userInitiated:false);exit(0);});
  });}
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:Colors.transparent,
    body:LayoutBuilder(builder:(context,box){
      final content=CassetteMiniPill(
      transfer:const MiniTransferView(receiving:true,fraction:.47,speed:'3.20 MiB/s',finalizing:false,payloadMoving:true),
      pinned:false,onRestore:()=>api.restore(userInitiated:true),onTogglePin:()async{},onCancel:()async{},
      );
      if(box.maxWidth<=400&&box.maxHeight<=200&&box.maxHeight>0&&(box.maxWidth/box.maxHeight-202/96).abs()<.04)return SizedBox.expand(child:content);
      final width=math.min(box.maxWidth,box.maxHeight*202/96);
      return Center(child:SizedBox(width:width,height:width*96/202,child:content));
    }));
  @override void dispose(){WindowsMiniWindowApi.channel.setMethodCallHandler(null);_timeout?.cancel();super.dispose();}
}
