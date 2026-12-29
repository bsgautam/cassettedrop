import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/receive_folder.dart';
import '../lib/storage_capacity.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel=MethodChannel('test/cassettedrop/folder');
  Map<String,dynamic> known()=>{'selected':true,'valid':true,'localProvider':true,'location':'Selected folder','generation':'abcd1234',
    'destinationFreeBytes':12*gib,'destinationMaxFileBytes':0x7fffffffffffffff,'destinationVolumeId':'volume',
    'temporaryFreeBytes':12*gib,'temporaryMaxFileBytes':0x7fffffffffffffff,'temporaryVolumeId':'volume'};
  test('selection and capacity fail closed; Android SAF requires manual per-file confirmation',(){
    final valid=ReceiveFolderSnapshot.fromMap(known(),android:false);
    expect(valid.preflight(gib,automatic:true)!.outcome,CapacityOutcome.ready);
    final small=ReceiveFolderSnapshot.fromMap({...known(),'destinationFreeBytes':gib},android:false);
    expect(small.preflight(gib,automatic:true)!.outcome,CapacityOutcome.blocked);
    final revoked=ReceiveFolderSnapshot.fromMap({'selected':true,'valid':false,'location':'Unavailable'},android:false);
    expect(revoked.valid,false);expect(revoked.selected,true);
    expect(revoked.preflight(1,automatic:false)!.outcome,CapacityOutcome.blocked);
    final saf=ReceiveFolderSnapshot.fromMap({...known(),'destinationFreeBytes':null,'destinationMaxFileBytes':null,'destinationVolumeId':null},android:true);
    expect(saf.preflight(gib,automatic:true)!.outcome,CapacityOutcome.blocked);
    expect(saf.preflight(gib,automatic:false)!.outcome,CapacityOutcome.needsDestinationConfirmation);
    expect(saf.preflight(gib,automatic:false,confirmed:true)!.outcome,CapacityOutcome.ready);
    expect(saf.preflight(2*gib+1,automatic:false,confirmed:true)!.outcome,CapacityOutcome.blocked);
  });
  test('native bridge confirms exact generation, actual save and cancels chooser without reset',()async{
    final seen=<MethodCall>[];
    final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel,(call)async{
      seen.add(call);
      if(call.method=='getReceiveFolder')return known();
      if(call.method=='chooseReceiveFolder')return null;
      if(call.method=='resetReceiveFolder')return {'selected':false,'valid':true,'location':'Default'};
      if(call.method=='saveVerifiedFolder')return {'path':r'C:\Chosen\file-new.txt','name':'file-new.txt','location':'Chosen','size':1};
      return null;
    });
    addTearDown(()=>messenger.setMockMethodCallHandler(channel,null));
    final bridge=ReceiveFolderBridge(channel:channel,android:false),folder=await bridge.describe();
    expect(await bridge.choose(),isNull);
    final actual=await bridge.save(folder:folder,id:'file12345678',path:'private/incoming.part',name:'file.txt',size:1,manual:false,unknownCapacityConfirmed:false);
    expect(actual,r'C:\Chosen\file-new.txt');
    final payload=seen.last.arguments as Map;expect(payload['generation'],'abcd1234');expect(payload['size'],1);
    expect((await bridge.reset()).selected,false);
    final android=ReceiveFolderBridge(channel:channel,android:true);
    await expectLater(android.save(folder:folder,id:'file12345678',path:'private/incoming.part',name:'file.txt',size:1,manual:false,unknownCapacityConfirmed:false),throwsStateError);
  });
}
