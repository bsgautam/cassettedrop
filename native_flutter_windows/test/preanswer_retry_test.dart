import 'package:flutter_test/flutter_test.dart';
import '../lib/remembered_reconnect.dart';
void main(){
 test('bounded asymmetric fast retry, repeated failure backs off',(){
   expect(rememberedPreAnswerRetryDelay(1,windows:true),const Duration(seconds:2));
   expect(rememberedPreAnswerRetryDelay(1,windows:false),const Duration(seconds:3));
   for(final platform in [true,false]){
     expect(rememberedPreAnswerRetryDelay(2,windows:platform),const Duration(seconds:5));
     expect(rememberedPreAnswerRetryDelay(3,windows:platform),const Duration(seconds:10));
     expect(rememberedPreAnswerRetryDelay(4,windows:platform),const Duration(seconds:15));
     expect(rememberedPreAnswerRetryDelay(5,windows:platform),const Duration(seconds:30));
     expect(rememberedPreAnswerRetryDelay(100,windows:platform),const Duration(seconds:45));
   }
 });
 test('fast path rejects stale record, paused foreground, explicit stop and any answer/ACK or transfer',(){
   bool allowed({bool transient=true,bool same=true,bool foreground=true,bool consent=true,bool attempted=false,bool ack=false,bool connected=false,bool transfer=false})=>eligibleRememberedPreAnswerRetry(transient:transient,sameRecord:same,foreground:foreground,allowed:consent,answerAttempted:attempted,acknowledged:ack,connected:connected,activeTransfer:transfer);
   expect(allowed(),true);
   expect(allowed(transient:false),false);
   expect(allowed(same:false),false);
   expect(allowed(foreground:false),false);
   expect(allowed(consent:false),false);
   expect(allowed(attempted:true),false);
   expect(allowed(ack:true),false);
   expect(allowed(connected:true),false);
   expect(allowed(transfer:true),false);
 });
}
