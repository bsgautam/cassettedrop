// Review-only native entry point. Never used for production packaging.
// Simulated byte fraction solely for reviewing actual cassette artwork and
// actual runner-owned HWND contour; not an end-to-end file transfer.
import 'dart:async';
import 'dart:io';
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
  @override void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_)async{
    if(!await api.enter()){exit(3);}
    // Wait one rendered frame at the native size before reporting readiness.
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds:400));
    if(!mounted)exit(4);
    await File(widget.readyPath).writeAsString('MINI_VISUAL_FIXTURE_READY',flush:true);
    _timeout=Timer(const Duration(seconds:30),()async{await api.restore(userInitiated:false);exit(0);});
  });}
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:Colors.transparent,
    body:SizedBox.expand(child:CassetteMiniPill(
      transfer:const MiniTransferView(receiving:true,fraction:.47,speed:'3.20 MiB/s',finalizing:false,payloadMoving:true),
      pinned:false,onRestore:()=>api.restore(userInitiated:true),onTogglePin:()async{},onCancel:()async{},
    )));
  @override void dispose(){_timeout?.cancel();super.dispose();}
}
