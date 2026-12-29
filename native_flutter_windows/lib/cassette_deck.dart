import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'appearance.dart';

// Share and compact native view use this same cassette painter.
// Tight mode crops the exact outer stroke at x=9..211,y=11..107.
const cassetteMiniSize=Size(280,133);
class CassetteDeck extends StatefulWidget{
  final bool active;final int? percent;final bool tight;
  const CassetteDeck({super.key,required this.active,this.percent,this.tight=false});
  @override State<CassetteDeck> createState()=>_CassetteDeckState();
}
class _CassetteDeckState extends State<CassetteDeck> with SingleTickerProviderStateMixin{
  late final AnimationController _turns=AnimationController(vsync:this,duration:const Duration(milliseconds:2700));
  bool _reduceMotion=false;
  void _sync(){
    if(widget.active&&!_reduceMotion){if(!_turns.isAnimating)_turns.repeat();}
    else if(_turns.isAnimating)_turns.stop();
  }
  @override void didChangeDependencies(){super.didChangeDependencies();_reduceMotion=MediaQuery.disableAnimationsOf(context);_sync();}
  @override void didUpdateWidget(covariant CassetteDeck oldWidget){super.didUpdateWidget(oldWidget);_sync();}
  @override Widget build(BuildContext context)=>Semantics(label:widget.percent==null?'Cassette illustration':'File transfer progress',value:widget.percent==null?null:'${widget.percent}%',child:RepaintBoundary(child:CustomPaint(painter:CassettePainter(active:widget.active,turns:_turns,percent:widget.percent,tight:widget.tight,palette:CassettePalette.of(context)))));
  @override void dispose(){_turns.dispose();super.dispose();}
}
class CassettePainter extends CustomPainter{
  final bool active;final Animation<double> turns;final int? percent;final CassettePalette palette;final bool tight;
  CassettePainter({required this.active,required this.turns,this.percent,this.tight=false,CassettePalette? palette}):palette=palette??CassettePalette.forTheme(Brightness.dark,cassetteDefaultAccent),super(repaint:turns);
  @override void paint(Canvas c,Size s){
    if(tight){c.save();c.scale(s.width/202,s.height/96);c.translate(-9,-11);s=const Size(220,118);}
    final p=Paint()..color=palette.tapeBody;final r=RRect.fromRectAndRadius(Rect.fromLTWH(10,12,s.width-20,s.height-24),const Radius.circular(17));c.drawRRect(r,p);
    p.color=percent==null?palette.accent:palette.tapeTrack;p.style=PaintingStyle.stroke;p.strokeWidth=2;c.drawRRect(r,p);
    if(percent!=null&&percent!>0){final outline=Path()..addRRect(r);final metric=outline.computeMetrics().first;p.color=palette.accent;p.strokeCap=StrokeCap.round;c.drawPath(metric.extractPath(0,metric.length*(percent!.clamp(0,100)/100)),p);}
    p.style=PaintingStyle.fill;
    p.color=palette.tapeWindow;c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(35,35,s.width-70,53),const Radius.circular(7)),p);
    final y=61.5;for(final x in [s.width*.32,s.width*.68]){
      p.color=palette.accent;c.drawCircle(Offset(x,y),18,p);p.color=palette.accentInk;c.drawCircle(Offset(x,y),9,p);p.color=palette.surface;c.drawCircle(Offset(x,y),4,p);
      c.save();c.translate(x,y);c.rotate((x<s.width/2?1:-1)*turns.value*math.pi*2);
      p.color=palette.accentInk;p.strokeWidth=2;p.strokeCap=StrokeCap.round;
      for(var k=0;k<6;k++){final a=k*math.pi/3;p.strokeWidth=k==0?3:2;c.drawLine(Offset(math.cos(a)*(k==0?9:10),math.sin(a)*(k==0?9:10)),Offset(math.cos(a)*16,math.sin(a)*16),p);}c.restore();
    }
    p.color=active||percent==100?palette.accent:palette.tapeTrack;c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(65,94,s.width-130,13),const Radius.circular(3)),p);
    if(percent!=null){final text=TextPainter(text:TextSpan(text:'$percent%',style:TextStyle(color:active||percent==100?palette.accentInk:palette.tapeInk,fontWeight:FontWeight.w800,fontSize:11)),textDirection:TextDirection.ltr)..layout();text.paint(c,Offset((s.width-text.width)/2,94+(13-text.height)/2));text.dispose();}
    if(tight)c.restore();
  }
  @override bool shouldRepaint(CassettePainter old)=>old.active!=active||old.turns!=turns||old.percent!=percent||old.palette!=palette||old.tight!=tight;
}

