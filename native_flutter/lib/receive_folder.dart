import 'dart:io';
import 'package:flutter/services.dart';
import 'storage_capacity.dart';

/// User-owned folder selection; peer metadata cannot choose a path or URI.
class ReceiveFolderSnapshot{
  final bool selected,valid,localProvider;
  final String location;
  final String? generation;
  final VolumeCapacity? temporary,destination;
  const ReceiveFolderSnapshot({required this.selected,required this.valid,required this.location,this.generation,this.localProvider=false,this.temporary,this.destination});
  const ReceiveFolderSnapshot.unavailable():this(selected:false,valid:false,location:'Receive location unavailable');
  factory ReceiveFolderSnapshot.fromMap(Map<String,dynamic> raw,{required bool android}){
    final selected=raw['selected'],valid=raw['valid'],location=raw['location'];
    if(selected is! bool||valid is! bool||location is! String||location.isEmpty)throw const FormatException('Invalid native folder state.');
    if(!selected)return ReceiveFolderSnapshot(selected:false,valid:valid,location:'Downloads/CassetteDrop');
    if(!valid)return ReceiveFolderSnapshot(selected:true,valid:false,location:location);
    final generation=raw['generation'];
    if(generation is! String||generation.isEmpty||generation.length>128)throw const FormatException('Invalid native folder revision.');
    final local=raw['localProvider']==true;
    int? bytes(String k){final v=raw[k];return v is int&&v>=0?v:null;}
    String? volume(String k){final v=raw[k];return v is String&&v.isNotEmpty?v:null;}
    return ReceiveFolderSnapshot(selected:true,valid:valid,location:location,generation:generation,localProvider:local,
      temporary:VolumeCapacity(volumeId:volume('temporaryVolumeId'),freeBytes:bytes('temporaryFreeBytes'),
        // Android app internal cache is bounded by this app's current 2 GiB
        // policy, not a claim about its measured filesystem maximum.
        maxFileBytes:android?currentManualLimit:bytes('temporaryMaxFileBytes'),writable:valid,supportedLocal:local),
      destination:VolumeCapacity(volumeId:volume('destinationVolumeId'),freeBytes:bytes('destinationFreeBytes'),
        maxFileBytes:bytes('destinationMaxFileBytes'),writable:valid,supportedLocal:local));
  }
  bool get unknownDestination=>selected&&(destination?.freeBytes==null||destination?.maxFileBytes==null);
  ReceiptCapacityPlan? preflight(int size,{required bool automatic,bool confirmed=false}){
    if(!selected)return null;
    if(!valid||!localProvider||temporary==null||destination==null){
      return const ReceiptCapacityPlan(CapacityOutcome.blocked,CapacityReason.missingPermission,0,0,false,false);
    }
    return planReceipt(fileBytes:size,mode:automatic?ReceiptMode.automatic:ReceiptMode.manual,
      temporary:temporary!,destination:destination!,confirmedUnknownDestination:confirmed);
  }
}
class ReceiveFolderBridge{
  final MethodChannel channel;
  final bool android;
  ReceiveFolderBridge({this.channel=const MethodChannel('in.cassettedrop/native_files'),bool? android}):android=android??Platform.isAndroid;
  Future<ReceiveFolderSnapshot> describe() async{
    final raw=await channel.invokeMapMethod<String,dynamic>('getReceiveFolder');
    if(raw==null)throw StateError('Receive location unavailable.');
    return ReceiveFolderSnapshot.fromMap(raw,android:android);
  }
  Future<ReceiveFolderSnapshot?> choose()async{
    final raw=await channel.invokeMapMethod<String,dynamic>('chooseReceiveFolder');
    return raw==null?null:ReceiveFolderSnapshot.fromMap(raw,android:android);
  }
  Future<ReceiveFolderSnapshot> reset()async{
    final raw=await channel.invokeMapMethod<String,dynamic>('resetReceiveFolder');
    if(raw==null)throw StateError('Could not reset receive location.');
    return ReceiveFolderSnapshot.fromMap(raw,android:android);
  }
  Future<String> save({required ReceiveFolderSnapshot folder,required String id,required String path,required String name,required int size,required bool manual,required bool unknownCapacityConfirmed})async{
    if(!folder.selected||!folder.valid||folder.generation==null)throw StateError('Selected folder unavailable.');
    if(android&&(!manual||!unknownCapacityConfirmed))throw StateError('Android custom destination requires per-file confirmation.');
    final data=await channel.invokeMapMethod<String,dynamic>('saveVerifiedFolder',{
      'id':id,'generation':folder.generation,'path':path,'name':name,'size':size,
      'manual':manual,'unknownCapacityConfirmed':unknownCapacityConfirmed,
    });
    if(data==null||data['size']!=size||data['name'] is! String||data['location'] is! String)throw StateError('Destination could not be verified.');
    if(android){if(data['uri'] is! String)throw StateError('Destination could not be verified.');return '${data['location']} / ${data['name']}';}
    if(data['path'] is! String||(data['path'] as String).isEmpty)throw StateError('Destination could not be verified.');
    return data['path'] as String;
  }
}
