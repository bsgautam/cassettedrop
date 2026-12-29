// Test-only native Windows engine probe. Not the production entrypoint.
// Run with CASSETTEDROP_CI_PROBE_OUTPUT pointing to a disposable CI file.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'lan_pairing.dart';
import 'transfer.dart';

const String _probeOutput='CASSETTEDROP_CI_PROBE_OUTPUT';

// Only public SDP media grammar, never actual SDP, candidate addresses,
// credentials, fingerprints, session ID, tokens, raw exception strings.
String _mediaToken(String value){
  if(RegExp(r'^[A-Za-z0-9/+_-]{1,32}$').hasMatch(value))return value;
  return '<unrecognized>';
}
Map<String,Object?> _shape(String sdp){
  final media=<Map<String,Object?>>[];
  final sctp=<Map<String,Object?>>[];
  var hostCandidates=0;
  for(final raw in sdp.split('\n')){
    final line=raw.trim();
    if(line.startsWith('m=')){
      final f=line.split(RegExp(r'\s+'));
      media.add({
        'fieldCount':f.length,
        'media':f.isNotEmpty?_mediaToken(f[0].substring(2)):'',
        'protocol':f.length>2?_mediaToken(f[2]):'',
        'formatCount':f.length>3?f.length-3:0,
        'formats':f.skip(3).take(8).map(_mediaToken).toList(),
      });
    }else if(line.startsWith('a=sctp-port:')){
      final value=line.substring('a=sctp-port:'.length);
      sctp.add({'attribute':'sctp-port','portNumeric':int.tryParse(value)!=null});
    }else if(line.startsWith('a=sctpmap:')){
      final fields=line.substring('a=sctpmap:'.length).split(RegExp(r'\s+'));
      sctp.add({'attribute':'sctpmap','fieldCount':fields.length,'portNumeric':fields.isNotEmpty&&int.tryParse(fields[0])!=null,'format':fields.length>1?_mediaToken(fields[1]):'', 'streamCountNumeric':fields.length>2&&int.tryParse(fields[2])!=null});
    }else if(line.startsWith('a=candidate:')&&line.contains(' typ host')){hostCandidates++;}
  }
  return {'mLineCount':media.length,'media':media,'sctpAttributes':sctp,'hostCandidateCount':hostCandidates};
}
String _reason(Object error){
  final text=error.toString().toLowerCase();
  if(text.contains('only data-channel pairing'))return 'data_channel_shape_rejected';
  if(text.contains('no host candidate'))return 'no_exact_selected_host_candidate';
  if(text.contains('selected')&&text.contains('ipv4'))return 'selected_ipv4_rejected';
  if(text.contains('address already in use'))return 'lan_bind_unavailable';
  if(text.contains('candidate'))return 'ice_candidate_policy_rejected';
  if(text.contains('socket'))return 'local_socket_error';
  if(error is TimeoutException)return 'timed_out';
  return 'other_${error.runtimeType}';
}
Future<RTCSessionDescription> _gather(RTCPeerConnection peer,RTCSessionDescription desc)async{
  final complete=Completer<void>();
  peer.onIceGatheringState=(s){if(s==RTCIceGatheringState.RTCIceGatheringStateComplete&&!complete.isCompleted)complete.complete();};
  await peer.setLocalDescription(desc);
  if(peer.iceGatheringState==RTCIceGatheringState.RTCIceGatheringStateComplete&&!complete.isCompleted)complete.complete();
  await Future.any([complete.future,Future<void>.delayed(const Duration(seconds:9))]);
  final local=await peer.getLocalDescription();
  if(local?.sdp==null)throw StateError('No local SDP');
  return local!;
}
Future<String?> _probe(Map<String,Object?> result,{required bool explicitDataOnly})async{
  String? selected;
  RTCPeerConnection? peer,answerPeer;RTCDataChannel? channel,remoteChannel;LanPairingHost? listener;
  try{
    result['stage']='native_create_peer';
    final p=await createPeerConnection({'iceServers':[]},{});
    peer=p;
    channel=await p.createDataChannel('cassettedrop',RTCDataChannelInit()..ordered=true);
    final open=Completer<void>();
    channel.onDataChannelState=(state){if(state==RTCDataChannelState.RTCDataChannelOpen&&!open.isCompleted)open.complete();};
    result['stage']='native_gather_offer';
    final offer=await _gather(p,explicitDataOnly?await p.createOffer(dataChannelOnlySdpConstraints):await p.createOffer());
    final raw=offer.sdp!;
    result['nativeOfferShape']=_shape(raw);
    final candidates=await availableLanIpv4();
    result['localPrivateIpv4Count']=candidates.length;
    String? chosen,filtered;
    for(final ip in candidates){
      try{filtered=filterLanSdp(raw,ip);chosen=ip;break;}catch(_){}
    }
    result['exactSelectedCandidateAvailable']=filtered!=null;
    selected=chosen;
    if(chosen!=null&&filtered!=null){
      result['filteredOfferShape']=_shape(filtered);
      result['stage']='strict_lan_validator';
      try{
        // Same exact single-use local-only module as Quick Pair. No client,
        // no external endpoint, and close the private listener immediately.
        listener=await LanPairingHost.start(localIpv4:chosen,offer:jsonEncode(PairCode('offer',randomId(),filtered).toJson()),onAnswer:(_){});
        result['validatorOutcome']='accepted';
        result['quickPairTokenCreated']=listener.token.startsWith('CDLAN1.')&&listener.token.length==90;
      }catch(e){result['validatorOutcome']=_reason(e);}
      finally{try{await listener?.close();}catch(_){}listener=null;}
    }else{result['validatorOutcome']='not_attempted_no_exact_private_host_candidate';}
    // Check default-answer behaviour on another local native engine only
    // after generating the explicit data-channel-only offer. No media tracks.
    if(explicitDataOnly){
      result['stage']='native_gather_answer';
      try{
        final q=await createPeerConnection({'iceServers':[]},{});
        answerPeer=q;
        final received=Completer<bool>();
        final payload=Uint8List.fromList([0x43,0x44,0x01,0x02,0x03,0xff]);
        q.onDataChannel=(ch){remoteChannel=ch;ch.onMessage=(m){
          if(received.isCompleted)return;
          final bytes=m.isBinary?m.binary:Uint8List(0);
          var equal=bytes.length==payload.length;
          for(var k=0;equal&&k<bytes.length;k++){if(bytes[k]!=payload[k])equal=false;}
          received.complete(equal);
        };};
        await q.setRemoteDescription(RTCSessionDescription(filtered??raw,'offer'));
        // Current Android app uses createAnswer() without explicit constraints.
        final answer=await _gather(q,await q.createAnswer());
        result['nativeDefaultAnswerShape']=_shape(answer.sdp!);
        await p.setRemoteDescription(RTCSessionDescription(answer.sdp,'answer'));
        if(channel.state!=RTCDataChannelState.RTCDataChannelOpen)await open.future.timeout(const Duration(seconds:8));
        await channel.send(RTCDataChannelMessage.fromBinary(payload));
        result['localDataChannelBytesVerified']=await received.future.timeout(const Duration(seconds:5));
      }catch(e){result['nativeDefaultAnswerOutcome']=_reason(e);}
    }
    result['stage']='completed';
  }catch(e){result['probeOutcome']=_reason(e);}
  finally{
    try{await listener?.close();}catch(_){}
    try{await remoteChannel?.close();}catch(_){}
    try{await channel?.close();}catch(_){}
    try{await answerPeer?.close();await answerPeer?.dispose();}catch(_){}
    try{await peer?.close();await peer?.dispose();}catch(_){}
  }
  return selected;
}
Future<void> main(List<String> args)async{
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home:Scaffold(body:Center(child:Text('CassetteDrop native CI diagnostic')))));
  final defaultOffer=<String,Object?>{'stage':'initializing','quickPairTokenCreated':false};
  final explicitOffer=<String,Object?>{'stage':'initializing','quickPairTokenCreated':false};
  final production=<String,Object?>{'stage':'initializing','quickPairTokenCreated':false};
  final result=<String,Object?>{'probe':'native_windows_webrtc_media_shape','defaultOffer':defaultOffer,'explicitDataOnlyOffer':explicitOffer,'productionQuickPair':production};
  String? chosen;
  try{await _probe(defaultOffer,explicitDataOnly:false).timeout(const Duration(seconds:22));}
  catch(e){defaultOffer['probeOutcome']=_reason(e);}
  try{chosen=await _probe(explicitOffer,explicitDataOnly:true).timeout(const Duration(seconds:38));}
  catch(e){explicitOffer['probeOutcome']=_reason(e);}
  if(chosen==null){
    production['stage']='not_attempted_no_exact_private_candidate';
  }else{
    final controller=TransferController();
    try{
      production['stage']='production_controller_start';
      await controller.createQuickInvite(chosen).timeout(const Duration(seconds:24));
      final token=controller.quickToken;
      production['quickPairTokenCreated']=token!=null&&token.length==90&&token.startsWith('CDLAN1.');
      production['stage']=production['quickPairTokenCreated']==true?'token_created':'no_token';
    }catch(e){production['outcome']=_reason(e);}
    finally{
      try{await controller.reset().timeout(const Duration(seconds:4));production['closed']=controller.quickToken==null;}catch(_){production['closed']=false;}
      controller.dispose();
    }
  }
  // Exercise the actual OS-backed plugin in the private CI runner with a
  // disposable synthetic key. Never touch the production remembered record.
  final vaultResult=<String,Object?>{'writeRead':false,'deleted':false};
  result['secureVaultProbe']=vaultResult;
  const vault=FlutterSecureStorage(wOptions:WindowsOptions(useBackwardCompatibility:false));
  final key='cassettedrop_ci_probe_'+randomId(8),value='synthetic native vault fixture';
  try{
    await vault.write(key:key,value:value).timeout(const Duration(seconds:4));
    vaultResult['writeRead']=await vault.read(key:key).timeout(const Duration(seconds:4))==value;
  }catch(e){vaultResult['outcome']=_reason(e);}
  finally{
    try{await vault.delete(key:key).timeout(const Duration(seconds:4));vaultResult['deleted']=await vault.read(key:key).timeout(const Duration(seconds:4))==null;}
    catch(e){vaultResult['cleanupOutcome']=_reason(e);}
  }
  final report=const JsonEncoder.withIndent('  ').convert(result);
  final path=args.isNotEmpty?args.first:Platform.environment[_probeOutput];
  if(path!=null&&path.isNotEmpty){await File(path).writeAsString(report,flush:true);}
  try{stdout.writeln(report);}catch(_){}
  // Validator failure is an observed diagnostic outcome, not a failed run.
  exit(defaultOffer.containsKey('nativeOfferShape')&&explicitOffer.containsKey('nativeOfferShape')?0:2);
}
