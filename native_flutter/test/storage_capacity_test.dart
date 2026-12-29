import 'package:flutter_test/flutter_test.dart';
import 'package:cassettedrop_native/storage_capacity.dart';

void main(){
 const n=0x7fffffffffffffff;
 VolumeCapacity volume({String? id='a',int? free=30*gib,int? max=n,bool write=true,bool local=true})=>
   VolumeCapacity(volumeId:id,freeBytes:free,maxFileBytes:max,writable:write,supportedLocal:local);
 ReceiptCapacityPlan plan({int bytes=gib,ReceiptMode mode=ReceiptMode.manual,
   VolumeCapacity? temp,VolumeCapacity? dest,int used=0,int limit=currentManualLimit,bool consent=false})=>
     planReceipt(fileBytes:bytes,mode:mode,temporary:temp??volume(),
       destination:dest??volume(id:'b'),autoSessionBytes:used,
       verifiedManualLimit:limit,confirmedUnknownDestination:consent);
 test('future manual limit explicitly configured, current defaults unchanged',(){
  expect(plan(bytes:2*gib+1).reason,CapacityReason.fileQuota);
  expect(plan(bytes:5*gib,limit:5*gib).outcome,CapacityOutcome.ready);
  expect(plan(bytes:10*gib,limit:10*gib).outcome,CapacityOutcome.ready);
  expect(plan(bytes:10*gib+1,limit:10*gib).reason,CapacityReason.fileQuota);
  expect(plan(bytes:n).reason,CapacityReason.fileQuota);
  expect(plan(limit:n).reason,CapacityReason.invalidSize);
  expect(plan(bytes:-1).reason,CapacityReason.invalidSize);
 });
 test('auto-save quotas cannot be raised by manual config, overflow safe',(){
  expect(plan(bytes:2*gib+1,mode:ReceiptMode.automatic,limit:10*gib).reason,CapacityReason.fileQuota);
  expect(plan(bytes:gib,used:3*gib,mode:ReceiptMode.automatic).outcome,CapacityOutcome.ready);
  expect(plan(bytes:gib,used:3*gib+1,mode:ReceiptMode.automatic).reason,CapacityReason.sessionQuota);
  expect(plan(bytes:1,used:n,mode:ReceiptMode.automatic).reason,CapacityReason.sessionQuota);
 });
 test('permission and local-only provider',(){
  expect(plan(dest:volume(write:false)).reason,CapacityReason.missingPermission);
  expect(plan(dest:volume(local:false)).reason,CapacityReason.unsupportedDestination);
 });
 test('FAT32 rejects a 4 GiB file and permits one byte less',(){
  final fat=VolumeCapacity.windows(volumeId:'f',freeBytes:30*gib,fileSystem:'FAT32',writable:true,supportedLocal:true);
  expect(plan(bytes:4*gib,limit:5*gib,dest:fat).reason,CapacityReason.destinationFileLimit);
  expect(plan(bytes:fat32MaxFileBytes,limit:5*gib,dest:fat).outcome,CapacityOutcome.ready);
  expect(plan(bytes:4*gib,limit:5*gib,temp:fat).reason,CapacityReason.temporaryFileLimit);
 });
 test('copy reserves temp plus destination on same or unknown volume',(){
  final p=plan(bytes:5*gib,limit:10*gib,dest:volume(id:'a'));
  expect(p.possiblySharedVolume,true);
  expect(p.temporaryRequiredBytes,10*gib+64*mib);
  expect(plan(bytes:5*gib,limit:10*gib,temp:volume(free:9*gib),dest:volume(id:'a')).reason,CapacityReason.insufficientSharedSpace);
  expect(plan(bytes:5*gib,limit:10*gib,temp:volume(id:null,free:9*gib),dest:volume(id:'b')).reason,CapacityReason.insufficientSharedSpace);
  expect(plan(bytes:5*gib,limit:10*gib,temp:volume(free:6*gib),dest:volume(id:'b',free:6*gib)).outcome,CapacityOutcome.ready);
  expect(plan(bytes:5*gib,limit:10*gib,temp:volume(free:5*gib)).reason,CapacityReason.insufficientTemporarySpace);
  expect(plan(bytes:5*gib,limit:10*gib,dest:volume(id:'b',free:5*gib)).reason,CapacityReason.insufficientDestinationSpace);
 });
 test('unknown temp fails closed; unknown destination needs specific manual consent',(){
  expect(plan(temp:volume(free:null)).reason,CapacityReason.temporarySpaceUnknown);
  expect(plan(temp:volume(max:null)).reason,CapacityReason.temporaryFileLimit);
  final unknown=volume(id:null,free:null,max:null);
  expect(plan(dest:unknown).outcome,CapacityOutcome.needsDestinationConfirmation);
  expect(plan(dest:unknown,consent:true).outcome,CapacityOutcome.ready);
  expect(plan(dest:unknown,consent:true).destinationCapacityUnverified,true);
  expect(plan(dest:unknown,mode:ReceiptMode.automatic,consent:true).reason,CapacityReason.destinationCapacityUnknown);
  expect(plan(dest:volume(free:-1)).reason,CapacityReason.invalidSize);
  expect(plan(dest:volume(max:1)).reason,CapacityReason.destinationFileLimit);
 });
}
