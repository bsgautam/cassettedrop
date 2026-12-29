// Foreground-only, authenticated one-record discovery coordinator.
// Never sends files, never trusts names/IPs, never exposes a root or token.
import 'dart:async';
import 'dart:io';
import 'remembered_discovery.dart';
import 'remembered_vault.dart';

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
Duration rememberedRetryDelay(int completedAttempts)=>Duration(seconds:completedAttempts<3?12:45);

Future<String?> rememberedInterfaceNameForIp(String ip)async{
  final matches=(await rememberedLanInterfaces()).where((a)=>a.ipv4==ip).toList();return matches.length==1?matches.single.name:null;
}

class RememberedReconnect {
  RememberedDiscoveryHost? _host;
  RememberedDiscoveryClient? _client;
  Timer? _retry,_interfaceGuard;
  int _generation=0;
  bool _running=false;
  Future<void> _closing=Future.value();
  bool get running=>_running;
  Future<void> stop(){
    _generation++;_running=false;_retry?.cancel();_retry=null;_interfaceGuard?.cancel();_interfaceGuard=null;
    final c=_client,h=_host;_client=null;_host=null;
    final before=_closing;
    _closing=(()async{await before;try{await c?.cancel();}catch(_){}try{await h?.close();}catch(_){}})();
    return _closing;
  }
  Future<void> _awaitClosing()async{while(true){final close=_closing;await close;if(identical(close,_closing))return;}}
  Future<void> start({
    required RememberedRecord record,
    required bool Function() stillIdle,
    required Future<RememberedLease> Function(String localIpv4,String remoteIpv4) createLease,
    required Future<void> Function(String token,String localIpv4) joinLease,
    required void Function(String) status,
  })async{
    await _awaitClosing();
    if(_running||!stillIdle()||(!Platform.isAndroid&&!Platform.isWindows))return;
    final generation=++_generation;_running=true;
    bool live()=>_generation==generation&&_running;
    try{
      final selected=chooseRememberedInterface(await rememberedLanInterfaces(),record.interfaceName);
      if(!live())return;if(!stillIdle()){_running=false;return;}
      if(selected==null){_running=false;status('Choose a private Wi-Fi adapter or use QR pairing.');return;}
      final ip=selected.ipv4;
      if(Platform.isWindows){
        final root=record.copyRoot();
        RememberedDiscoveryHost host;
        try{
          host=await RememberedDiscoveryHost.start(localIpv4:ip,roots:{record.id:root},createLease:(peerId,remoteIpv4)async{
            if(!live()||!stillIdle()||peerId!=record.id)throw const RememberedDiscoveryException('Remembered device unavailable.');
            return createLease(ip,remoteIpv4);
          });
        }finally{root.fillRange(0,root.length,0);}
        if(!live()||!stillIdle()){await host.close();if(live())_running=false;return;}
        _host=host;status('Ready for remembered device on this Wi-Fi.');
        _interfaceGuard=Timer.periodic(const Duration(seconds:5),(_)async{
          try{final found=chooseRememberedInterface(await rememberedLanInterfaces(),record.interfaceName);if(live()&&(found==null||found.ipv4!=ip||found.name!=selected.name)){await stop();status('Network changed. Reconnect or use QR pairing.');}}catch(_){if(live()){await stop();status('Network unavailable. Use QR pairing.');}}
        });
      }else{
        Future<void> attempt(int number)async{
          if(!live())return;if(!stillIdle()){_running=false;return;}
          try{
            final current=chooseRememberedInterface(await rememberedLanInterfaces(),record.interfaceName);
            if(!live())return;if(!stillIdle()){_running=false;return;}
            if(current==null||current.ipv4!=ip||current.name!=selected.name){_running=false;status('Network changed. Reconnect or use QR pairing.');return;}
            status('Looking for remembered device…');
            final root=record.copyRoot();
            RememberedDiscoveryClient client;
            try{client=await RememberedDiscoveryClient.start(localIpv4:ip,root:root);}
            finally{root.fillRange(0,root.length,0);}
            // Subscribe immediately; cancellation cannot create an unhandled future.
            final result=client.result.then<String?>((v)=>v,onError:(_)=>null);
            if(!live()||!stillIdle()){await client.cancel();await result;if(live())_running=false;return;}
            _client=client;final token=await result;
            if(identical(_client,client))_client=null;
            if(!live())return;if(!stillIdle()){_running=false;return;}
            if(token!=null){_running=false;await joinLease(token,ip);return;}
            status(number<3?'Remembered device not nearby. Retrying…':'Waiting for remembered device on this Wi-Fi.');
            _retry=Timer(rememberedRetryDelay(number),(){if(live()&&stillIdle())unawaited(attempt(number<3?number+1:3));});
          }catch(_){if(live()){_running=false;status('Remembered device unavailable. Use QR pairing.');}}
        }
        await attempt(1);
      }
    }catch(_){if(live()){_running=false;status('Remembered discovery unavailable. Retrying shortly.');_retry=Timer(const Duration(seconds:12),(){if(_generation==generation&&!_running&&stillIdle())unawaited(start(record:record,stillIdle:stillIdle,createLease:createLease,joinLease:joinLease,status:status));});}}
  }
}
