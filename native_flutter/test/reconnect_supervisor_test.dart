import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import '../lib/remembered_reconnect.dart';
import '../lib/remembered_vault.dart';

RememberedRecord fixture()=>RememberedRecord.create(root:List<int>.generate(32,(i)=>i+1),peerName:'Fixture',interfaceName:'wifi',allowAutoReceive:false);
const wifi=RememberedLanInterface('wifi','192.168.4.12');
void main(){
  testWidgets('phone starts before Windows and keeps retrying until authenticated lease arrives',(tester)async{
    final record=fixture();var hostOnline=false,allowed=true,attempts=0,joins=0;
    late RememberedReconnect supervisor;
    supervisor=RememberedReconnect(hostMode:false,interfaces:()async=>[wifi],retryDelay:(_)=>const Duration(milliseconds:20),createClient:(ip,root)async{
      attempts++;final result=Completer<String>();final timer=Timer(const Duration(milliseconds:5),(){if(hostOnline){result.complete('fixture-authenticated-lease');}else{result.completeError(StateError('offline'));}});
      return RememberedClientHandle(result.future,()async{timer.cancel();if(!result.isCompleted)result.completeError(StateError('canceled'));});
    });
    try{
      final start=supervisor.start(record:record,stillIdle:()=>true,stillAllowed:()=>allowed,createLease:(_,__)async=>throw StateError('not host'),joinLease:(token,ip)async{joins++;allowed=false;await supervisor.stop();},status:(_){});
      await tester.pump();await tester.pump(const Duration(milliseconds:5));await start;
      expect(attempts,1);expect(joins,0);expect(supervisor.running,true);
      hostOnline=true;await tester.pump(const Duration(milliseconds:20));await tester.pump(const Duration(milliseconds:5));await tester.pump();
      expect(attempts,2);expect(joins,1);expect(supervisor.running,false);
      await tester.pump(const Duration(seconds:1));expect(attempts,2);
    }finally{await supervisor.stop();record.erase();}
  });
  testWidgets('missing and changed adapter reselects preferred private route and rebinds host',(tester)async{
    final record=fixture();var addresses=<RememberedLanInterface>[],binds=0,closes=0;
    final supervisor=RememberedReconnect(hostMode:true,interfaces:()async=>addresses,retryDelay:(_)=>const Duration(milliseconds:20),createHost:(ip,id,root,lease)async{
      binds++;return RememberedHostHandle(()async{closes++;});
    });
    try{
      await supervisor.start(record:record,stillIdle:()=>true,stillAllowed:()=>true,createLease:(_,__)async=>throw StateError('unused'),joinLease:(_,__)async{},status:(_){});
      expect(binds,0);expect(supervisor.running,true);
      addresses=[wifi];await tester.pump(const Duration(milliseconds:20));await tester.pump();
      expect(binds,1);expect(supervisor.hostReady,true);
      addresses=[const RememberedLanInterface('wifi','192.168.5.12')];
      await tester.pump(const Duration(seconds:5));await tester.pump();expect(closes,1);
      await tester.pump(const Duration(milliseconds:20));await tester.pump();expect(binds,2);
      await supervisor.stop();expect(closes,2);await tester.pump(const Duration(seconds:10));expect(binds,2);
    }finally{await supervisor.stop();record.erase();}
  });
  testWidgets('authenticated lease route failure does not permanently stop; stop cancels subsequent retries',(tester)async{
    final record=fixture();var attempts=0,joins=0,allowed=true;
    late RememberedReconnect supervisor;
    supervisor=RememberedReconnect(hostMode:false,interfaces:()async=>[wifi],retryDelay:(_)=>const Duration(milliseconds:20),createClient:(ip,root)async{
      attempts++;return RememberedClientHandle(Future.value('fixture-lease'),()async{});
    });
    try{
      await supervisor.start(record:record,stillIdle:()=>true,stillAllowed:()=>allowed,createLease:(_,__)async=>throw StateError('unused'),joinLease:(token,ip)async{joins++;if(joins==1)throw StateError('route temporarily unavailable');allowed=false;await supervisor.stop();},status:(_){});
      expect(attempts,1);expect(supervisor.running,true);
      await tester.pump(const Duration(milliseconds:20));await tester.pump();expect(attempts,2);expect(joins,2);expect(supervisor.running,false);
      await tester.pump(const Duration(seconds:1));expect(attempts,2);
    }finally{await supervisor.stop();record.erase();}
  });
}
