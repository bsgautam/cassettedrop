// Foreground-only, authenticated one-record discovery coordinator.
// Never sends files, never trusts names/IPs, never exposes a root or token.
import 'dart:async';
import 'dart:io';
import 'remembered_discovery.dart';
import 'remembered_vault.dart';
import 'connection_diagnostics.dart';

class RememberedLanInterface {
  final String name,ipv4;
  const RememberedLanInterface(this.name,this.ipv4);
}
bool _private4(String ip){
  final f=ip.split('.');if(f.length!=4)return false;
  final a=<int>[];for(final s in f){final n=int.tryParse(s);if(n==null||n<0||n>255||n.toString()!=s)return false;a.add(n);}
  return a[3]!=0&&a[3]!=255&&(a[0]==10||(a[0]==172&&a[1]>=16&&a[1]<=31)||(a[0]==192&&a[1]==168));
}
Future<List<RememberedLanInterface>> rememberedLanInterfaces()async{
  final result=<RememberedLanInterface>[];
  for(final nic in await NetworkInterface.list(type:InternetAddressType.IPv4,includeLoopback:false,includeLinkLocal:false)){
    if(nic.name.trim().isEmpty)continue;
    for(final a in nic.addresses){if(_private4(a.address))result.add(RememberedLanInterface(nic.name,a.address));}
  }
  return result;
}
RememberedLanInterface? chooseRememberedInterface(List<RememberedLanInterface> available,String preferred){
  final items=available.where((a)=>_private4(a.ipv4)).toList();
  final matching=items.where((a)=>a.name==preferred).toList();
  if(matching.length==1)return matching.single;
  if(matching.isNotEmpty)return null;
  return items.length==1?items.single:null;
}
/// Quick initial discovery, then bounded foreground backoff (one peer only).
Duration rememberedRetryDelay(int completedAttempts)=>Duration(seconds:switch(completedAttempts.clamp(1,5)){1=>2,2=>5,3=>10,4=>20,_=>45});

Future<String?> rememberedInterfaceNameForIp(String ip)async{
  final matches=(await rememberedLanInterfaces()).where((a)=>a.ipv4==ip).toList();return matches.length==1?matches.single.name:null;
}

class RememberedHostHandle{
  final Future<void> Function() close;
  const RememberedHostHandle(this.close);
}
class RememberedClientHandle{
  final Future<String> result;
  final Future<void> Function() cancel;
  const RememberedClientHandle(this.result,this.cancel);
}
typedef DiscoveryHostFactory=Future<RememberedHostHandle> Function(String ip,String id,List<int> root,Future<RememberedLease> Function(String,String) createLease);
typedef DiscoveryClientFactory=Future<RememberedClientHandle> Function(String ip,List<int> root);

Future<RememberedHostHandle> _nativeHost(String ip,String id,List<int> root,Future<RememberedLease> Function(String,String) createLease)async{
  final host=await RememberedDiscoveryHost.start(localIpv4:ip,roots:{id:root},createLease:createLease);
  return RememberedHostHandle(host.close);
}
Future<RememberedClientHandle> _nativeClient(String ip,List<int> root)async{
  final client=await RememberedDiscoveryClient.start(localIpv4:ip,root:root);
  return RememberedClientHandle(client.result,client.cancel);
}

/// A foreground one-record supervisor, not a one-shot attempt. All queued
/// work belongs to a generation; stopping invalidates callbacks before any
/// socket/lease cleanup awaits. Transport factories are test-injectable.
class RememberedReconnect {
  final Future<List<RememberedLanInterface>> Function() interfaces;
  final DiscoveryHostFactory createHost;
  final DiscoveryClientFactory createClient;
  final bool hostMode,supported;
  final Duration Function(int) retryDelay;
  RememberedReconnect({Future<List<RememberedLanInterface>> Function()? interfaces,
    DiscoveryHostFactory? createHost,DiscoveryClientFactory? createClient,bool? hostMode,
    Duration Function(int)? retryDelay}):
    interfaces=interfaces??rememberedLanInterfaces,createHost=createHost??_nativeHost,createClient=createClient??_nativeClient,
    hostMode=hostMode??Platform.isWindows,supported=hostMode!=null||Platform.isWindows||Platform.isAndroid,
    retryDelay=retryDelay??rememberedRetryDelay;
  RememberedHostHandle? _host;
  RememberedClientHandle? _client;
  Timer? _retry,_interfaceGuard;
  int _generation=0;
  bool _running=false;
  Future<void> _closing=Future.value();
  bool get running=>_running;
  bool get hostReady=>_running&&_host!=null;
  Future<void> _closeCurrent(){
    final c=_client,h=_host;_client=null;_host=null;
    final before=_closing;
    _closing=(()async{await before;try{await c?.cancel();}catch(_){}try{await h?.close();}catch(_){}})();
    return _closing;
  }
  Future<void> stop(){
    _generation++;_running=false;_retry?.cancel();_retry=null;_interfaceGuard?.cancel();_interfaceGuard=null;
    return _closeCurrent();
  }
  Future<void> _awaitClosing()async{while(true){final close=_closing;await close;if(identical(close,_closing))return;}}

  Future<void> start({
    required RememberedRecord record,
    required bool Function() stillIdle,
    required bool Function() stillAllowed,
    required Future<RememberedLease> Function(String localIpv4,String remoteIpv4) createLease,
    required Future<void> Function(String token,String localIpv4) joinLease,
    required void Function(String) status,
    void Function(ConnectionStage)? trace,
  })async{
    await _awaitClosing();
    if(_running||!stillAllowed()||!stillIdle()||!supported)return;
    final generation=++_generation;_running=true;
    bool live()=>_generation==generation&&_running&&stillAllowed();
    void report(String value,ConnectionStage stage){if(live()){trace?.call(stage);status(value);}}
    report('Starting remembered-device discovery…',ConnectionStage.discoveryStarting);
    late Future<void> Function(int) attempt;
    void schedule(int number,{Duration? after}){
      if(!live())return;
      _retry?.cancel();
      final delay=after??retryDelay(number);
      _retry=Timer(delay,(){_retry=null;if(live())unawaited(attempt(number<5?number+1:5));});
    }
    attempt=(int number)async{
      if(!live())return;
      // A valid pairing may still be finishing. Do not replace or disrupt it.
      // Revisit only while foreground consent remains and the slot is idle.
      if(!stillIdle()){schedule(number,after:const Duration(seconds:5));return;}
      try{
        final selected=chooseRememberedInterface(await interfaces(),record.interfaceName);
        if(!live())return;
        if(!stillIdle()){schedule(number,after:const Duration(seconds:5));return;}
        if(selected==null){
          report('Waiting for an eligible private Wi-Fi adapter…',ConnectionStage.adapterUnavailable);
          schedule(number);return;
        }
        trace?.call(ConnectionStage.adapterEligible);
        final ip=selected.ipv4;
        if(hostMode){
          final root=record.copyRoot();
          RememberedHostHandle host;
          try{
            host=await createHost(ip,record.id,root,(peerId,remoteIpv4)async{
              if(!live()||!stillIdle()||peerId!=record.id)throw const RememberedDiscoveryException('Remembered device unavailable.');
              return createLease(ip,remoteIpv4);
            });
          }finally{root.fillRange(0,root.length,0);}
          if(!live()||!stillIdle()){await host.close();if(live())schedule(number);return;}
          _host=host;report('Ready for remembered device on this Wi-Fi.',ConnectionStage.discoveryHostReady);
          bool checking=false;
          _interfaceGuard?.cancel();
          _interfaceGuard=Timer.periodic(const Duration(seconds:5),(_)async{
            if(!live()||checking)return;checking=true;
            try{
              final found=chooseRememberedInterface(await interfaces(),record.interfaceName);
              if(!live())return;
              if(found!=null&&found.ipv4==ip&&found.name==selected.name)return;
              _interfaceGuard?.cancel();_interfaceGuard=null;
              report('Wi-Fi changed. Looking for an eligible adapter…',ConnectionStage.adapterUnavailable);
              await _closeCurrent();if(live())schedule(1);
            }catch(_){if(live()){
              _interfaceGuard?.cancel();_interfaceGuard=null;
              report('Wi-Fi temporarily unavailable. Retrying…',ConnectionStage.adapterUnavailable);
              await _closeCurrent();if(live())schedule(number);
            }}finally{checking=false;}
          });
        }else{
          report('Looking for remembered device…',ConnectionStage.discoveryLooking);
          final root=record.copyRoot();
          RememberedClientHandle client;
          try{client=await createClient(ip,root);}finally{root.fillRange(0,root.length,0);}
          // Subscribe immediately; cancellation cannot leak an unhandled error.
          final result=client.result.then<String?>((v)=>v,onError:(_)=>null);
          if(!live()||!stillIdle()){await client.cancel();await result;if(live())schedule(number);return;}
          _client=client;final token=await result;
          if(identical(_client,client))_client=null;
          if(!live())return;
          if(!stillIdle()){schedule(number);return;}
          if(token!=null){
            try{await joinLease(token,ip);}catch(_){
              if(live())report('Remembered route unavailable. Retrying…',ConnectionStage.discoveryFailed);
            }
            // Controller stops this supervisor after secure connection.
            // If joining failed before creating a session, keep trying.
            if(live())schedule(stillIdle()?number:1,after:stillIdle()?null:const Duration(seconds:5));
            return;
          }
          report(number<5?'Remembered device not nearby. Retrying…':'Waiting for remembered device on this Wi-Fi.',ConnectionStage.discoveryRetry);
          schedule(number);
        }
      }catch(_){if(live()){report('Remembered discovery temporarily unavailable. Retrying…',ConnectionStage.discoveryFailed);schedule(number);}}
    };
    await attempt(1);
  }
}

/// Fast retry only after a classified transient failure before any answer/ACK.
bool eligibleRememberedPreAnswerRetry({required bool transient,required bool sameRecord,required bool foreground,required bool allowed,required bool answerAttempted,required bool acknowledged,required bool connected,required bool activeTransfer})=>
 transient&&sameRecord&&foreground&&allowed&&!answerAttempted&&!acknowledged&&!connected&&!activeTransfer;
Duration rememberedPreAnswerRetryDelay(int consecutiveFailures,{required bool windows})=>Duration(seconds:switch(consecutiveFailures.clamp(1,6)){1=>windows?2:3,2=>5,3=>10,4=>15,5=>30,_=>45});
