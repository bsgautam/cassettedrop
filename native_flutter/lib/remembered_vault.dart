// Remembered roots live only in the operating system backed encrypted vault.
// No plaintext file, preference, app-history or network fallback.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'remember_enrollment.dart';

class RememberedRecord {
  final String id,peerName,interfaceName;
  final bool allowAutoReceive;
  final Uint8List _root;
  RememberedRecord._(this.id,this.peerName,this.interfaceName,this.allowAutoReceive,this._root);
  factory RememberedRecord.create({required List<int> root,required String peerName,required String interfaceName,required bool allowAutoReceive}){
    if(root.length!=32||root.any((v)=>v<0||v>255)||peerName.trim().isEmpty||peerName.runes.length>50||interfaceName.trim().isEmpty||interfaceName.length>256||RegExp(r'[\x00-\x1f\x7f]').hasMatch(peerName)||RegExp(r'[\x00-\x1f\x7f]').hasMatch(interfaceName))throw StateError('Invalid remembered record');
    final copy=Uint8List.fromList(root);return RememberedRecord._(rememberedRootId(copy),peerName,interfaceName,allowAutoReceive,copy);
  }
  Uint8List copyRoot()=>Uint8List.fromList(_root);
  Map<String,dynamic> toVaultJson()=>{'v':1,'id':id,'peer':peerName,'interface':interfaceName,'allowAutoReceive':allowAutoReceive,'root':encodeRememberRoot(_root)};
  static RememberedRecord fromVaultJson(String raw){
    if(raw.length>2048)throw StateError('Invalid remembered record');
    final j=jsonDecode(raw);
    if(j is! Map||j.length!=6||j['v']!=1||j['id'] is! String||j['peer'] is! String||j['interface'] is! String||j['allowAutoReceive'] is! bool||j['root'] is! String)throw StateError('Invalid remembered record');
    final root=decodeRememberRoot(j['root']);if(root==null)throw StateError('Invalid remembered root');
    try{
      final r=RememberedRecord.create(root:root,peerName:j['peer'],interfaceName:j['interface'],allowAutoReceive:j['allowAutoReceive']);
      if(r.id!=j['id']){r.erase();throw StateError('Invalid remembered root identity');}return r;
    }finally{root.fillRange(0,root.length,0);}
  }
  void erase()=>_root.fillRange(0,_root.length,0);
  @override String toString()=>'Remembered device record (redacted)';
}
class RememberedVault {
  static const _active='cassettedrop_remembered_v1_active',_provisional='cassettedrop_remembered_v1_provisional',_revoked='cassettedrop_remembered_v1_revoked';
  // One record in this initial release. Both persistent receiver consent and
  // root are encrypted together. Disable migration/backups; fail closed.
  final FlutterSecureStorage _vault=const FlutterSecureStorage(
    aOptions:AndroidOptions(resetOnError:false,migrateOnAlgorithmChange:false,migrateWithBackup:false,storageNamespace:'cassettedrop-remembered-v1'),
    wOptions:WindowsOptions(useBackwardCompatibility:false),
  );
  void _requirePlatform(){if(!Platform.isAndroid&&!Platform.isWindows)throw UnsupportedError('Remembered devices require the platform secure vault.');}
  Future<RememberedRecord?> load()async{
    _requirePlatform();
    // An abandoned provisional write was never committed by both peers.
    await _vault.delete(key:_provisional);
    if(await _vault.read(key:_revoked)=='yes'){try{await _vault.delete(key:_active);}catch(_){}return null;}
    final raw=await _vault.read(key:_active);return raw==null?null:RememberedRecord.fromVaultJson(raw);
  }
  Future<void> prepare(RememberedRecord record)async{_requirePlatform();await _vault.write(key:_provisional,value:jsonEncode(record.toVaultJson()));}
  Future<void> commit(RememberedRecord record)async{
    _requirePlatform();final raw=await _vault.read(key:_provisional);
    if(raw==null)throw StateError('Remembered preparation missing');
    final saved=RememberedRecord.fromVaultJson(raw);
    try{if(saved.id!=record.id||saved.allowAutoReceive!=record.allowAutoReceive||saved.peerName!=record.peerName||saved.interfaceName!=record.interfaceName)throw StateError('Remembered preparation changed');
      await _vault.write(key:_active,value:raw);await _vault.delete(key:_provisional);await _vault.delete(key:_revoked);
    }finally{saved.erase();}
  }
  Future<void> restore(RememberedRecord? previous)async{_requirePlatform();if(previous==null){await _vault.delete(key:_active);}else{await _vault.write(key:_active,value:jsonEncode(previous.toVaultJson()));}await _vault.delete(key:_provisional);}
  Future<void> abortPreparation()async{_requirePlatform();await _vault.delete(key:_provisional);}
  Future<void> forget()async{_requirePlatform();await _vault.write(key:_revoked,value:'yes');await _vault.delete(key:_provisional);await _vault.delete(key:_active);}
}
