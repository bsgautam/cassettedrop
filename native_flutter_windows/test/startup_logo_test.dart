import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';
void main(){
  testWidgets('brand startup does not conceal the UI and respects reduced motion',(tester)async{
    final motion=AnimationController(vsync:tester,duration:const Duration(milliseconds:200));
    addTearDown(motion.dispose);
    Widget view(bool reduced)=>MaterialApp(home:MediaQuery(data:MediaQueryData(disableAnimations:reduced),child:Scaffold(body:Column(children:[StartupCassetteLogo(progress:motion,size:30),const Text('Share ready')]))));
    double opacity()=>tester.widget<Opacity>(find.descendant(of:find.byType(StartupCassetteLogo),matching:find.byType(Opacity))).opacity;
    await tester.pumpWidget(view(false));
    expect(find.text('Share ready').hitTestable(),findsOneWidget);
    expect(opacity(),closeTo(.84,.001));
    motion.forward();await tester.pump();await tester.pump(const Duration(milliseconds:100));expect(opacity(),greaterThan(.84));
    await tester.pump(const Duration(milliseconds:100));expect(opacity(),1);
    motion.value=0;await tester.pumpWidget(view(true));expect(opacity(),1);
    expect(tester.takeException(),isNull);
  });
}
