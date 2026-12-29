import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'pair_qr.dart';
import 'lan_pairing.dart';
import 'transfer.dart';

const teal=Color(0xff9cefe4),dark=Color(0xff0a1524),surface=Color(0xff122539),border=Color(0xff29475e);
void main(){WidgetsFlutterBinding.ensureInitialized();runApp(const CassetteDropApp());}
class CassetteDropApp extends StatelessWidget{
  const CassetteDropApp({super.key});
  @override Widget build(BuildContext context)=>MaterialApp(debugShowCheckedModeBanner:false,title:'CassetteDrop',theme:ThemeData(useMaterial3:true,brightness:Brightness.dark,colorScheme:ColorScheme.fromSeed(seedColor:teal,brightness:Brightness.dark,surface:surface),scaffoldBackgroundColor:dark,inputDecorationTheme:const InputDecorationTheme(border:OutlineInputBorder())),home:const Home());
}
class Home extends StatefulWidget{
  final bool? desktopPreview;
  final TransferController? controllerOverride;
  final Future<List<String>> Function()? lanAddressProvider;
  const Home({super.key,this.desktopPreview,this.controllerOverride,this.lanAddressProvider});
  @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home>{
  late final controller=widget.controllerOverride??TransferController();final input=TextEditingController();final device=TextEditingController();
  int tab=0;
  bool manualExpanded=false,_quickStarting=false;
  PairCode? _seenManualOutput;
  int _quickAttempt=0;
  String? _quickFailure;
  bool get _windowsUi=>widget.desktopPreview??Platform.isWindows;
  @override void initState(){super.initState();controller.addListener(_changed);controller.initialize().then((_) {if(mounted)device.text=controller.localName;});}
  void _changed(){if(mounted)setState((){final output=controller.output;if(output!=null&&!identical(output,_seenManualOutput))manualExpanded=true;_seenManualOutput=output;});}
  @override void dispose(){controller.removeListener(_changed);controller.dispose();input.dispose();device.dispose();super.dispose();}
  Future<void> _run(Future<void> Function() work)async{try{await work();}catch(e){controller.error(e);if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}}
  Future<void> _import(String raw)async{
    if(raw.trim().startsWith('CDLAN1.')){await _importQuick(raw.trim());return;}
    try{
      final code=PairCode.parse(raw);
      if(!mounted)return;
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(code.type=='offer'?'Review pairing invite':'Review pairing answer'),content:Text(code.type=='offer'?'Generate a response for this private invite? Compare the fingerprint on both devices before trusting.':'Connect to the existing matching invite? Compare the fingerprint on both devices.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(code.type=='offer'?'Generate answer':'Connect'))]));
      if(yes==true)await _run(()=>controller.pairWith(code));
    }catch(e){controller.error(e);}
  }
  Future<void> _scan()async{
    if(!Platform.isAndroid&&!Platform.isIOS){controller.error('Camera QR scanning is unavailable on Windows. Paste the answer or invite link.');return;}
    final raw=await Navigator.of(context).push<String>(MaterialPageRoute(builder:(_)=>const ScanPage()));
    if(raw!=null&&mounted)await _import(raw);
  }
  Future<void> _choose()async{
    if(!controller.canSend)return;
    await _run(()async{
      final file=await FilePicker.pickFile();if(file==null)return;
      final path=file.path;
      if(path==null||path.isEmpty)throw StateError('Selected file is not available as a local path.');
      await controller.offerFile(File(path));
    });
  }
  Future<String?> _selectLanAddress(List<String> ips,{required String title,required String message,required String action,Map<String,String> labels=const {}})async{
    if(!mounted)return null;
    return showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),
      content:ConstrainedBox(constraints:const BoxConstraints(maxWidth:320),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(message),const SizedBox(height:14),
        for(final ip in ips)Padding(padding:const EdgeInsets.only(bottom:8),child:FilledButton(onPressed:()=>Navigator.pop(ctx,ip),child:Text(labels[ip]?.isNotEmpty==true?'$action • $ip  (${labels[ip]})':'$action • $ip'))),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))],
    ));
  }
  Future<void> _createQuick()async{
    if(_quickStarting)return;
    var attempt=_quickAttempt;
    try{
      final labels=widget.lanAddressProvider==null?await availableLanIpv4Labels():<String,String>{for(final ip in await widget.lanAddressProvider!())ip:''};
      final ips=labels.keys.toList()..sort();
      if(ips.isEmpty)throw StateError('No private LAN IPv4 found. Join the same Wi-Fi or use manual pairing.');
      final ip=await _selectLanAddress(ips,title:'Create quick pair',message:'Choose the same Wi-Fi adapter. Creating this code allows auto-save from the verified scanned peer for this session only.',action:'Create & auto-save',labels:labels);
      if(ip==null||!mounted)return;
      attempt=++_quickAttempt;
      setState((){_quickStarting=true;_quickFailure=null;});
      await controller.createQuickInvite(ip,autoSave:true);
      if(!mounted||attempt!=_quickAttempt)return;
      if(controller.quickToken==null)throw StateError(controller.detail.isNotEmpty?controller.detail:'Quick pair did not create a QR. Retry or use manual pairing.');
      setState(()=>_quickStarting=false);
      await _showQuickQR();
    }catch(e){
      if(!mounted||attempt!=_quickAttempt)return;
      final message=e.toString().replaceFirst('Bad state: ','');
      setState((){_quickStarting=false;_quickFailure=message;});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));
    }finally{
      if(mounted&&attempt==_quickAttempt&&_quickStarting)setState(()=>_quickStarting=false);
    }
  }
  Future<void> _cancelQuick()async{
    ++_quickAttempt;
    if(mounted)setState((){_quickStarting=false;_quickFailure=null;});
    await _run(controller.reset);
  }
  Future<void> _importQuick(String raw)async{
    await _run(()async{
      if(!Platform.isAndroid)throw StateError('Scan this Windows quick-pair invitation on Android. Use manual pairing for other devices.');
      final invite=LanPairingClient.inspect(raw);
      final ips=(await availableLanIpv4()).where((ip)=>sameLanSubnet(ip,invite.host)).toList();
      if(ips.isEmpty)throw StateError('Phone is not on the Windows private /24 Wi-Fi network. Connect to the same Wi-Fi or use manual pairing.');
      final ip=await _selectLanAddress(ips,title:'Review Windows quick pair',message:'Connect to Windows at ${invite.host}? This allows auto-save from this verified peer until disconnect. No connection is made until you confirm.',action:'Connect & auto-save');
      if(ip==null||!mounted)return;
      await controller.joinQuickInvite(raw,ip,confirmed:true,autoSave:true);
    });
  }
  Future<void> _showQuickQR()async{
    final token=controller.quickToken;
    final expires=controller.quickExpiresAt;
    if(token==null||expires==null)return;
    final matrix=PairQrMatrix(token);
    await showDialog<void>(context:context,builder:(ctx){
      final size=MediaQuery.sizeOf(ctx);
      final side=math.max(0.0,math.min(248.0,math.min(size.width-56,size.height-190)));
      return Dialog(insetPadding:const EdgeInsets.all(12),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:352),child:SingleChildScrollView(child:Padding(padding:const EdgeInsets.all(16),child:AnimatedBuilder(animation:controller,builder:(context,_){
        final active=controller.quickToken==token&&DateTime.now().isBefore(expires);
        return Column(mainAxisSize:MainAxisSize.min,children:[
          Text('Quick pair',style:Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height:6),
          Text(active?'Scan in CassetteDrop on Android, then confirm.':'This invitation has been used, canceled or expired. Create a new one.',textAlign:TextAlign.center),
          const SizedBox(height:12),
          if(active&&side>matrix.paddedCount*2)...[
            SizedBox(width:side,height:side,child:PairQrView(matrix:matrix)),
            const SizedBox(height:8),Text('Expires at ${TimeOfDay.fromDateTime(expires.toLocal()).format(ctx)}',style:const TextStyle(color:teal)),
            const Text('Same Wi-Fi • auto-save until disconnect',textAlign:TextAlign.center,style:TextStyle(fontSize:12)),
          ],
          const SizedBox(height:12),
          Wrap(spacing:12,children:[
            if(active)OutlinedButton.icon(onPressed:()async{await Clipboard.setData(ClipboardData(text:token));if(ctx.mounted)Navigator.pop(ctx);if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Private quick-pair code copied')));},icon:const Icon(Icons.copy),label:const Text('Copy code')),
            FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
            if(active)TextButton(onPressed:(){Navigator.pop(ctx);_cancelQuick();},child:const Text('Cancel invite')),
          ]),
        ]);
      })))));
    });
  }
  Future<void> _showQR(PairCode code)async{
    final compact=code.compactLink;
    PairQrMatrix? matrix;
    if(compact.length<=2953){try{matrix=PairQrMatrix(compact);}catch(_){}}
    final qr=matrix;
    await showDialog<void>(context:context,builder:(ctx){
      final size=MediaQuery.sizeOf(ctx);
      final side=math.max(0.0,math.min(680.0,math.min(size.width-52,size.height-198)));
      return Dialog(insetPadding:const EdgeInsets.all(12),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:720),child:SingleChildScrollView(child:Padding(padding:const EdgeInsets.all(14),child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text(code.type=='offer'?'Invite • step 1/2':'Answer • step 2/2',style:Theme.of(ctx).textTheme.titleLarge),
        const SizedBox(height:6),
        Text(code.type=='offer'?'Scan on your other device. Return the answer to finish pairing.':'Scan or paste this answer on the inviting device.',textAlign:TextAlign.center),
        const SizedBox(height:10),
        if(qr!=null&&side>=qr.paddedCount*2)...[
          SizedBox(width:side,height:side,child:PairQrView(matrix:qr)),
          const SizedBox(height:6),
          Text('QR v${qr.version} • ${qr.moduleCount} × ${qr.moduleCount} modules',style:const TextStyle(fontSize:12,color:Colors.white60)),
        ]else const Padding(padding:EdgeInsets.all(12),child:Text('Pairing code is too dense to display clearly here. Copy the private link instead.')),
        const SizedBox(height:6),
        const Text('Keep the full white border visible. Hold the camera steady at a comfortable distance. Keep this link private.',textAlign:TextAlign.center,style:TextStyle(color:teal,fontSize:12)),
        const SizedBox(height:8),
        Wrap(alignment:WrapAlignment.center,spacing:12,children:[
          OutlinedButton.icon(onPressed:()async{await Clipboard.setData(ClipboardData(text:code.link));if(ctx.mounted)Navigator.pop(ctx);if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Private link copied')));},icon:const Icon(Icons.copy),label:const Text('Copy link')),
          FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
        ]),
      ])))));
    });
  }
  Future<void> _toggleTrust(bool enabled)async{
    if(!enabled){controller.trustForSession(false);return;}
    final target=controller.manualTrustTarget;
    if(target==null)return;
    final shown=controller.fingerprint;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Confirm manual pairing'),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Compare this fingerprint with '+controller.peer+' on the other device:'),
        const SizedBox(height:10),SelectableText(shown,style:const TextStyle(color:teal,fontSize:21,fontWeight:FontWeight.bold)),
        const SizedBox(height:10),const Text('Only if both fingerprints match, enable automatic receiving from this peer until disconnect.'),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Match & enable auto-save'))],
    ));
    if(yes==true)await _run(()async{controller.trustForSession(true,target:target,fingerprintMatched:true);});
  }
  List<Widget> _trustControls(){
    if(!controller.connected)return const [];
    if(controller.quickPairMode){
      if(!controller.quickPairAuthenticated)return const [Divider(),Text('Finishing secure pairing…',style:TextStyle(color:teal))];
      return [
        const Divider(),
        Text(controller.trustedAutoSave?(controller.autoSaveQuotaAvailable?'Auto-save on • this session only':'Auto-save limit reached • review incoming files'):'Auto-save off • review incoming files',style:const TextStyle(color:teal,fontWeight:FontWeight.w600)),
        if(controller.trustedAutoSave)TextButton(onPressed:()=>_toggleTrust(false),child:const Text('Turn off auto-save')),
      ];
    }
    if(controller.fingerprint.isEmpty)return const [];
    return [
      const Divider(),
      const Text('Manual pairing',style:TextStyle(color:teal)),
      SelectableText(controller.fingerprint,style:const TextStyle(fontSize:19,fontWeight:FontWeight.w800)),
      Text(controller.trustedAutoSave?(controller.autoSaveQuotaAvailable?'Auto-save on • this session only':'Auto-save limit reached • review incoming files'):'Incoming files require approval.',style:const TextStyle(color:Colors.white60,fontSize:12)),
      if(controller.trustedAutoSave)TextButton(onPressed:()=>_toggleTrust(false),child:const Text('Turn off auto-save'))
      else OutlinedButton(onPressed:controller.canTrust?()=>_toggleTrust(true):null,child:const Text('Auto-save for this session')),
    ];
  }
  Widget panel({required Widget child})=>Padding(padding:const EdgeInsets.only(bottom:10),child:Material(color:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18),side:const BorderSide(color:border)),clipBehavior:Clip.antiAlias,child:Padding(padding:const EdgeInsets.all(14),child:child)));
  Widget statusChip()=>Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:7),decoration:BoxDecoration(color:controller.connected?const Color(0xff164039):const Color(0xff1b344b),borderRadius:BorderRadius.circular(24)),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:168),child:Text(controller.status,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:controller.connected?teal:Colors.white70,fontSize:12,fontWeight:FontWeight.w600))));
  @override Widget build(BuildContext context){
    return LayoutBuilder(builder:(context,box){
      final desktop=(widget.desktopPreview??Platform.isWindows)&&box.maxWidth>=800;
      final tabs=const [NavigationDestination(icon:Icon(Icons.swap_horiz),label:'Share'),NavigationDestination(icon:Icon(Icons.history),label:'History'),NavigationDestination(icon:Icon(Icons.settings_outlined),label:'Settings')];
      if(!desktop)return Scaffold(appBar:AppBar(backgroundColor:dark,title:Row(children:[Image.asset('assets/cassette-logo.png',width:28,height:28),const SizedBox(width:8),const Flexible(child:Text('CassetteDrop',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.w800)))]),actions:[Padding(padding:const EdgeInsets.only(right:12),child:Center(child:statusChip()))]),body:SafeArea(child:IndexedStack(index:tab,children:[_share(),_history(),_settings()])),bottomNavigationBar:NavigationBar(height:64,backgroundColor:const Color(0xff101e2f),selectedIndex:tab,onDestinationSelected:(i)=>setState(()=>tab=i),destinations:tabs));
      // At 125% DPI the same outer Windows footprint has only ~934 logical
      // pixels. Keep the two transfer panels, but let navigation wrap instead of
      // forcing a wide segmented control between the full logo and status.
      final compactHeader=box.maxWidth<1080||MediaQuery.textScalerOf(context).scale(14)>15.5;
      final brand=Row(mainAxisSize:MainAxisSize.min,children:[
        Image.asset('assets/cassette-logo.png',width:30,height:30),const SizedBox(width:8),const Text('CassetteDrop',style:TextStyle(fontWeight:FontWeight.w800,fontSize:20)),
      ]);
      final nav=compactHeader
        ?Wrap(alignment:WrapAlignment.center,spacing:8,runSpacing:6,children:[for(var i=0;i<tabs.length;i++)ChoiceChip(label:Text(tabs[i].label),avatar:tabs[i].icon,selected:tab==i,showCheckmark:false,onSelected:(_)=>setState(()=>tab=i))])
        :SegmentedButton<int>(segments:[for(var i=0;i<tabs.length;i++)ButtonSegment<int>(value:i,label:Text(tabs[i].label),icon:tabs[i].icon)],selected:{tab},onSelectionChanged:(values)=>setState(()=>tab=values.first),showSelectedIcon:false);
      return Scaffold(body:SafeArea(child:Column(children:[
        Padding(padding:EdgeInsets.symmetric(horizontal:24,vertical:compactHeader?10:14),
          child:compactHeader?Column(mainAxisSize:MainAxisSize.min,children:[
            SizedBox(width:double.infinity,child:Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:12,runSpacing:6,children:[brand,statusChip()])),
            const SizedBox(height:6),nav,
          ]):Row(children:[brand,Expanded(child:Center(child:nav)),statusChip()])),
        const Divider(height:1,color:border),
        Expanded(child:IndexedStack(index:tab,children:[_share(desktop:true),_history(),_settings()])),
        const Divider(height:1,color:border),const Padding(padding:EdgeInsets.symmetric(vertical:8,horizontal:24),child:SizedBox(width:double.infinity,child:Wrap(alignment:WrapAlignment.spaceBetween,spacing:12,runSpacing:4,children:[Text('CassetteDrop © 2026 Bhopendra Singh Gautam',style:TextStyle(color:Colors.white60,fontSize:12)),Text('Native desktop • encrypted peer-to-peer',style:TextStyle(color:Colors.white54,fontSize:12))]))),
      ])));
    });
  }
  Widget _share({bool desktop=false}){
    final t=controller.transfer,pending=controller.pending,output=controller.output;
    final quickNotice=_quickFailure??((controller.detail.toLowerCase().contains('quick pair')||controller.detail.toLowerCase().contains('quick-pair'))?controller.detail:null);
    final busy=_quickStarting||controller.pairing||t!=null||pending!=null;
    final panels=<Widget>[
      panel(child:Column(children:[
        SizedBox(height:118,width:220,child:CassetteDeck(active:tab==0&&t!=null&&!t.canceled&&!t.finalizing&&t.done<t.size&&(t.direction=='recv'||t.accepted))),
        const SizedBox(height:8),Text('Direct file transfer',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold)),
        Text(Platform.isWindows?'Native Windows • private peer-to-peer':'Native Android • private peer-to-peer',style:const TextStyle(color:Colors.white60)),
        const SizedBox(height:12),ConstrainedBox(constraints:const BoxConstraints(maxWidth:240),child:SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:controller.canSend?_choose:null,icon:const Icon(Icons.folder_open),label:const Text('Choose files')))),
        if(!controller.canSend)const Padding(padding:EdgeInsets.only(top:6),child:Text('Pair with a device before selecting a file.',style:TextStyle(fontSize:12,color:Colors.white60))),
      ])),
      panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('PAIR A DEVICE',style:TextStyle(color:teal,fontSize:12,fontWeight:FontWeight.bold,letterSpacing:1.1)),
        const SizedBox(height:8),Text(controller.peer.isEmpty?'No paired device':controller.peer,style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
        const SizedBox(height:10),
        if(_windowsUi)...[
          const Text('Quick pair on the same Wi-Fi • session auto-save.',style:TextStyle(color:Colors.white60,fontSize:12)),
          const SizedBox(height:8),
          Wrap(spacing:8,runSpacing:6,children:[
            FilledButton.icon(onPressed:busy?null:_createQuick,icon:_quickStarting?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.qr_code),label:Text(_quickStarting?'Preparing…':'Quick pair')),
            if(controller.quickToken!=null)FilledButton.tonalIcon(onPressed:_showQuickQR,icon:const Icon(Icons.qr_code),label:const Text('Show quick-pair QR')),
            if(_quickStarting)TextButton(onPressed:_cancelQuick,child:const Text('Cancel setup')),
          ]),
          if(_quickStarting)Padding(padding:const EdgeInsets.only(top:6),child:Semantics(liveRegion:true,child:Text(controller.pairing?controller.status:'Preparing the selected LAN address…',style:const TextStyle(color:teal,fontSize:12)))),
          if(quickNotice!=null&&!_quickStarting)Padding(padding:const EdgeInsets.only(top:8),child:Semantics(liveRegion:true,child:Text(quickNotice,style:TextStyle(color:_quickFailure!=null?Colors.orangeAccent:teal,fontSize:13)))),
        ],
        TextButton.icon(key:const Key('manual-pairing-toggle'),onPressed:()=>setState(()=>manualExpanded=!manualExpanded),icon:Icon(manualExpanded?Icons.expand_less:Icons.expand_more),label:const Text('Manual pairing')),
        if(manualExpanded)...[
          Wrap(spacing:8,runSpacing:6,children:[
            FilledButton.tonalIcon(onPressed:busy?null:()=>_run(controller.createInvite),icon:const Icon(Icons.add_link),label:const Text('Manual invite')),
            if(Platform.isAndroid||Platform.isIOS)OutlinedButton.icon(onPressed:busy?null:_scan,icon:const Icon(Icons.qr_code_scanner),label:const Text('Scan QR')),
          ]),
          if(output!=null)...[const SizedBox(height:8),Text(output.type=='offer'?'Invite ready • scan on other device':'Answer ready • return to inviter',style:const TextStyle(color:teal)),Wrap(spacing:8,children:[
            FilledButton.tonalIcon(onPressed:()=>_showQR(output),icon:const Icon(Icons.qr_code),label:const Text('Show QR')),
            TextButton.icon(onPressed:()async{await Clipboard.setData(ClipboardData(text:output.link));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Private link copied')));},icon:const Icon(Icons.copy),label:const Text('Copy link')),
          ])],
          const SizedBox(height:8),TextField(key:const Key('manual-link-input'),controller:input,minLines:1,maxLines:2,decoration:const InputDecoration(isDense:true,hintText:'Paste invite or answer',labelText:'Manual pairing link')),
          const SizedBox(height:6),Wrap(spacing:8,runSpacing:6,children:[
            OutlinedButton.icon(onPressed:busy?null:()async{final c=await Clipboard.getData(Clipboard.kTextPlain);if(mounted&&c?.text!=null)input.text=c!.text!;},icon:const Icon(Icons.paste),label:const Text('Paste')),
            FilledButton(onPressed:busy?null:()=>_import(input.text),child:const Text('Review link')),
          ]),
        ],
        if(!_quickStarting&&(controller.role!=null||controller.connected))TextButton(onPressed:t?.finalizing==true?null:()=>_run(controller.reset),child:Text(controller.connected?'Disconnect':'Cancel pairing')),
        ..._trustControls(),
      ])),
      if(pending!=null)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('INCOMING FILE',style:TextStyle(color:teal,fontWeight:FontWeight.bold)),const SizedBox(height:8),Text(pending.name,style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold)),Text(sizeText(pending.size)+' • From '+controller.peer),const SizedBox(height:12),Wrap(spacing:8,children:[FilledButton(onPressed:()=>_run(controller.accept),child:const Text('Accept & save')),OutlinedButton(onPressed:()=>_run(controller.reject),child:const Text('Reject'))])])),
      if(t!=null)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t.finalizing?'SAVING VERIFIED FILE':t.direction=='send'?'SENDING':'RECEIVING',style:const TextStyle(color:teal)),Text(t.name,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:18)),const SizedBox(height:9),LinearProgressIndicator(value:t.progress),const SizedBox(height:8),Text(sizeText(t.done)+' / '+sizeText(t.size)+' • '+t.speed),TextButton.icon(onPressed:t.finalizing?null:()=>_run(controller.cancel),icon:const Icon(Icons.close),label:Text(t.finalizing?'Saving…':'Cancel transfer'))])),
      if(controller.detail.isNotEmpty&&controller.detail!=quickNotice)panel(child:Row(children:[const Icon(Icons.info_outline,color:teal),const SizedBox(width:10),Expanded(child:Text(controller.detail))])),
      const Padding(padding:EdgeInsets.all(8),child:Text('Direct encrypted transfer • keep both apps open.',style:TextStyle(color:Colors.white54,fontSize:12))),
    ];
    if(!desktop){
      // At a small resized desktop viewport, real pairing/transfer actions
      // come first instead of a decorative cassette panel above the fold.
      final compactPanels=_windowsUi
        ?(pending!=null||t!=null?[panels[2],panels[1],panels[0],...panels.skip(3)]:[panels[1],panels[0],...panels.skip(2)])
        :panels;
      return ListView(key:const PageStorageKey('share-compact-list'),padding:const EdgeInsets.fromLTRB(12,8,12,12),children:compactPanels);
    }
    return Padding(padding:const EdgeInsets.fromLTRB(20,12,20,6),child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Expanded(flex:5,child:ListView(primary:false,key:const PageStorageKey('share-desktop-left'),children:[panels.first,...panels.skip(2)])),
      const SizedBox(width:20),
      Expanded(flex:4,child:ListView(primary:false,key:const PageStorageKey('share-desktop-right'),children:[panels[1]])),
    ]));
  }
  Widget _history()=>ListView(padding:const EdgeInsets.all(16),children:[
    Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('Transfer history',style:TextStyle(fontWeight:FontWeight.bold,fontSize:23)),OutlinedButton(onPressed:controller.history.isEmpty?null:()async{final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Clear history?'),content:const Text('This only clears metadata. Saved files are not deleted.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Clear'))]));if(ok==true)controller.clearHistory();},child:const Text('Clear'))]),
    const SizedBox(height:14),
    if(controller.history.isEmpty)const Center(child:Padding(padding:EdgeInsets.all(30),child:Text('No transfers yet.',style:TextStyle(color:Colors.white60)))),
    for(final h in controller.history)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(h.direction=='send'?Icons.upload:Icons.download,color:teal),const SizedBox(width:10),Expanded(child:Text(h.name,style:const TextStyle(fontWeight:FontWeight.bold))),Text(h.status,style:TextStyle(color:h.status=='Verified'?teal:Colors.orangeAccent))]),Text(sizeText(h.size)+' • '+h.peer),if(h.location.isNotEmpty)Text(h.location,style:const TextStyle(color:Colors.white60)),if(h.privatePath!=null)TextButton.icon(onPressed:()=>_run(()=>controller.exportHistory(h)),icon:const Icon(Icons.download),label:const Text('Export to Downloads'))])),
    if(controller.detail.isNotEmpty)Text(controller.detail,style:const TextStyle(color:Colors.white60)),
  ]);
  Widget _settings()=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Settings',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),const SizedBox(height:16),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('DEVICE IDENTITY',style:TextStyle(color:teal)),const SizedBox(height:10),TextField(controller:device,maxLength:50,decoration:const InputDecoration(labelText:'Device name'),onSubmitted:controller.setName),FilledButton(onPressed:(){controller.setName(device.text);FocusManager.instance.primaryFocus?.unfocus();},child:const Text('Save name'))])),
    panel(child:Column(children:[
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Save to Downloads'),subtitle:const Text('When supported, save verified incoming files to Downloads. Otherwise keep a private copy.'),value:controller.exportToDownloads,onChanged:(v)=>setState(()=>controller.exportToDownloads=v)),
      if(Platform.isAndroid)SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Transfer notifications'),subtitle:const Text('Privacy-safe incoming and complete alerts. Permission is requested only when enabled.'),value:controller.notifications,onChanged:(v)=>_run(()=>controller.setNotifications(v))),
    ])),
    panel(child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('CONNECTION & FILE LIMITS',style:TextStyle(color:teal)),SizedBox(height:8),Text('Files travel directly over an encrypted WebRTC data channel. Each file is checked with a SHA-256 integrity chain before saving. Native preview limit: 2 GiB per file. No server stores files. Quick Pair grants auto-save only to the verified peer for this session. Manual pairing defaults to approval. Auto-save is capped at 4 GiB and 64 files per session, then review is required.')])),
    if(!Platform.isWindows)const Center(child:Text('CassetteDrop © 2026 Bhopendra Singh Gautam',style:TextStyle(color:Colors.white60,fontSize:12))),
  ]);
}
class ScanPage extends StatefulWidget{const ScanPage({super.key});@override State<ScanPage> createState()=>_ScanPageState();}
class _ScanPageState extends State<ScanPage>{
  bool detected=false;
  String feedback='Hold steady. Keep all four corners and the white border in view. Move closer if the code looks small.';
  late final MobileScannerController camera=MobileScannerController(
    cameraResolution:const Size(1920,1080),
    facing:CameraFacing.back,
    formats:const [BarcodeFormat.qrCode],
    detectionSpeed:DetectionSpeed.normal,
    autoZoom:true,
  );
  String? _validated(Barcode barcode){
    final candidates=<String>[if(barcode.rawValue!=null)barcode.rawValue!];
    // Some QR readers return bytes instead of text. Never trust unvalidated content.
    final decoded=barcode.rawDecodedBytes;
    final bytes=decoded is DecodedBarcodeBytes?decoded.bytes:decoded is DecodedVisionBarcodeBytes?decoded.bytes:null;
    if(bytes!=null){try{candidates.add(utf8.decode(bytes));}catch(_){}}
    for(final candidate in candidates){try{final raw=candidate.trim();if(raw.startsWith('CDLAN1.')){LanPairingClient.inspect(raw);}else{PairCode.parse(raw);}return raw;}catch(_){}}
    return null;
  }
  void _found(BarcodeCapture capture){
    if(detected||!mounted||capture.barcodes.isEmpty)return;
    for(final barcode in capture.barcodes){
      final raw=_validated(barcode);
      if(raw!=null){detected=true;Navigator.of(context).pop(raw);return;}
    }
    const msg='QR detected but it is not a valid CassetteDrop pairing link. Try the invite again, or paste the copied link.';
    if(feedback!=msg)setState(()=>feedback=msg);
  }
  @override void dispose(){camera.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Scan private QR')),body:SafeArea(child:Column(children:[
    Expanded(child:MobileScanner(controller:camera,fit:BoxFit.contain,tapToFocus:true,onDetect:_found,onDetectError:(_,__) {if(mounted&&!detected)setState(()=>feedback='Camera scanner could not decode the frame. Tap to focus, try again or paste the pairing link.');},errorBuilder:(_,e)=>const Center(child:Padding(padding:EdgeInsets.all(20),child:Text('Camera unavailable or permission denied. Return and paste the private pairing link.'))))),
    Padding(padding:const EdgeInsets.all(16),child:Text(feedback,textAlign:TextAlign.center)),
    Padding(padding:const EdgeInsets.only(bottom:12),child:OutlinedButton.icon(onPressed:()=>Navigator.of(context).pop(),icon:const Icon(Icons.paste),label:const Text('Back to paste link'))),
  ])));
}
/// Only the cassette paint surface ticks. Layout and peer controls never
/// rebuild on the animation frame. Reduced-motion preference stops the ticker.
class CassetteDeck extends StatefulWidget{
  final bool active;
  const CassetteDeck({super.key,required this.active});
  @override State<CassetteDeck> createState()=>_CassetteDeckState();
}
class _CassetteDeckState extends State<CassetteDeck> with SingleTickerProviderStateMixin{
  late final AnimationController _turns=AnimationController(vsync:this,duration:const Duration(milliseconds:1800));
  bool _reduceMotion=false;
  void _sync(){
    if(widget.active&&!_reduceMotion){if(!_turns.isAnimating)_turns.repeat();}
    else if(_turns.isAnimating)_turns.stop();
  }
  @override void didChangeDependencies(){super.didChangeDependencies();_reduceMotion=MediaQuery.disableAnimationsOf(context);_sync();}
  @override void didUpdateWidget(covariant CassetteDeck oldWidget){super.didUpdateWidget(oldWidget);_sync();}
  @override Widget build(BuildContext context)=>RepaintBoundary(child:CustomPaint(painter:CassettePainter(active:widget.active,turns:_turns)));
  @override void dispose(){_turns.dispose();super.dispose();}
}
class CassettePainter extends CustomPainter{
  final bool active;final Animation<double> turns;
  CassettePainter({required this.active,required this.turns}):super(repaint:turns);
  @override void paint(Canvas c,Size s){
    final p=Paint()..color=const Color(0xff234258);final r=RRect.fromRectAndRadius(Rect.fromLTWH(10,12,s.width-20,s.height-24),const Radius.circular(17));c.drawRRect(r,p);
    p.color=teal;p.style=PaintingStyle.stroke;p.strokeWidth=2;c.drawRRect(r,p);p.style=PaintingStyle.fill;
    p.color=const Color(0xff0b1c2a);c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(35,35,s.width-70,53),const Radius.circular(7)),p);
    final y=61.5;for(final x in [s.width*.32,s.width*.68]){
      p.color=teal;c.drawCircle(Offset(x,y),18,p);p.color=dark;c.drawCircle(Offset(x,y),9,p);p.color=surface;c.drawCircle(Offset(x,y),4,p);
      c.save();c.translate(x,y);c.rotate((x<s.width/2?1:-1)*turns.value*math.pi*2);
      p.color=dark;p.strokeWidth=2;p.strokeCap=StrokeCap.round;
      for(var k=0;k<6;k++){final a=k*math.pi/3;c.drawLine(Offset(math.cos(a)*10,math.sin(a)*10),Offset(math.cos(a)*16,math.sin(a)*16),p);}c.restore();
    }
    p.color=active?teal:const Color(0xff476b81);c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(65,94,s.width-130,13),const Radius.circular(3)),p);
  }
  @override bool shouldRepaint(CassettePainter old)=>old.active!=active||old.turns!=turns;
}

