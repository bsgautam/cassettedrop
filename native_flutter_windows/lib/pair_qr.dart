import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// Keeps the exact same private pairing payload, with a standards-compliant
/// four-module white border and solid black, pixel-aligned modules.
class PairQrMatrix {
  static const int quietModules=4;
  final QrImage image;
  PairQrMatrix(String payload):image=QrImage(QrCode.fromData(data:payload,errorCorrectLevel:QrErrorCorrectLevel.L));
  int get moduleCount=>image.moduleCount;
  int get paddedCount=>moduleCount+quietModules*2;
  int get version=>(moduleCount-17)~/4;
  bool darkAt(int row,int column){
    final y=row-quietModules,x=column-quietModules;
    return y>=0&&x>=0&&y<moduleCount&&x<moduleCount&&image.isDark(y,x);
  }
  int pixelsPerModule(double logicalSide,double dpr)=>math.max(1,(logicalSide*dpr/paddedCount).floor());
}
class PairQrView extends StatelessWidget{
  final PairQrMatrix matrix;
  const PairQrView({super.key,required this.matrix});
  @override Widget build(BuildContext context)=>RepaintBoundary(child:CustomPaint(
    isComplex:true,willChange:false,painter:_MatrixPainter(matrix,MediaQuery.devicePixelRatioOf(context)),
  ));
}
class _MatrixPainter extends CustomPainter{
  final PairQrMatrix matrix;final double dpr;
  const _MatrixPainter(this.matrix,this.dpr);
  @override void paint(Canvas canvas,Size size){
    final side=math.min(size.width,size.height);
    final step=matrix.pixelsPerModule(side,dpr)/dpr;
    final extent=matrix.paddedCount*step;
    final ox=((size.width-extent)*dpr/2).floor()/dpr,oy=((size.height-extent)*dpr/2).floor()/dpr;
    final p=Paint()..color=Colors.white..isAntiAlias=false;
    canvas.drawRect(Offset.zero&size,p);
    p.color=Colors.black;
    for(var row=0;row<matrix.paddedCount;row++){
      var col=0;
      while(col<matrix.paddedCount){
        if(!matrix.darkAt(row,col)){col++;continue;}
        final start=col;
        while(col<matrix.paddedCount&&matrix.darkAt(row,col)){col++;}
        canvas.drawRect(Rect.fromLTWH(ox+start*step,oy+row*step,(col-start)*step,step),p);
      }
    }
  }
  @override bool shouldRepaint(_MatrixPainter old)=>old.matrix!=matrix||old.dpr!=dpr;
}
