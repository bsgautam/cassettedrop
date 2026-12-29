import 'dart:async';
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
import 'pairing_arbitration.dart';
import 'appearance.dart';
import 'mini_pill.dart';
import 'cassette_deck.dart';
export 'cassette_deck.dart';
import 'update_banner.dart';
import 'store_build.dart';

const teal=Color(0xff9cefe4),dark=Color(0xff0a1524),surface=Color(0xff122539),border=Color(0xff29475e);
void main(){WidgetsFlutterBinding.ensureInitialized();runApp(const CassetteDropApp());}
class CassetteDropApp extends StatefulWidget{
  final AppearanceController? appearanceOverride;
  const CassetteDropApp({super.key,this.appearanceOverride});
  @override State<CassetteDropApp> createState()=>_CassetteDropAppState();
}
class _CassetteDropAppState extends State<CassetteDropApp>{
  late final appearance=widget.appearanceOverride??AppearanceController();
  @override void initState(){super.initState();appearance.load();}
  @override void dispose(){if(widget.appearanceOverride==null)appearance.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AppearanceScope(controller:appearance,child:AnimatedBuilder(animation:appearance,builder:(context,_)=>MaterialApp(
    debugShowCheckedModeBanner:false,title:'CassetteDrop',
    theme:cassetteTheme(Brightness.light,appearance.settings.accent),
    darkTheme:cassetteTheme(Brightness.dark,appearance.settings.accent),
    themeMode:appearance.settings.mode,themeAnimationDuration:Duration.zero,home:const Home(),
  )));
}
class LanPairChoice {
  final String ip;final bool remember,futureAutoReceive;
  const LanPairChoice(this.ip,this.remember,this.futureAutoReceive);
}
class Home extends StatefulWidget{
  final bool? desktopPreview;
  final TransferController? controllerOverride;
  final Future<List<String>> Function()? lanAddressProvider;
  final MiniWindowApi? miniWindowOverride;
  const Home({super.key,this.desktopPreview,this.controllerOverride,this.lanAddressProvider,this.miniWindowOverride});
  @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home> with WidgetsBindingObserver,SingleTickerProviderStateMixin{
  late final controller=widget.controllerOverride??TransferController();final device=TextEditingController();
  CassettePalette get palette=>CassettePalette.of(context);
  Color get teal=>palette.accent;
  Color get dark=>palette.background;
  Color get surface=>palette.surface;
  Color get border=>palette.border;
  int tab=0;
  bool _incomingReview=false;
  late final AnimationController _brandIntro=AnimationController(vsync:this,duration:const Duration(milliseconds:200));
  bool _brandStarted=false;
  @override void didChangeDependencies(){super.didChangeDependencies();if(MediaQuery.disableAnimationsOf(context)){_brandIntro.value=1;_brandStarted=true;}else if(!_brandStarted){_brandStarted=true;_brandIntro.forward();}}
  Widget _brandLogo(double size)=>StartupCassetteLogo(progress:_brandIntro,size:size);
  bool _animationForeground=true;
  late final _mini=MiniModeSession(widget.miniWindowOverride??const WindowsMiniWindowApi());
  bool get _miniNative=>Platform.isWindows&&widget.desktopPreview==null&&widget.miniWindowOverride==null;
  bool get _miniEnabled=>AppearanceScope.maybeOf(context)?.settings.miniModeEnabled??false;
  String? _miniAttemptedId,_miniVerifiedId;
  bool _miniReceiving=false;
  void _maybeAutoMini(ActiveTransfer? t){
    if(!_windowsUi||!_miniEnabled||t==null||!t.payloadMoving||_mini.active||_miniAttemptedId==t.id)return;
    final id=t.id;_miniAttemptedId=id;
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_miniEnabled&&controller.transfer?.id==id&&controller.transfer?.payloadMoving==true&&!_mini.active)unawaited(_enterMini());});
  }
  final _updateBannerKey=GlobalKey();
  Widget _updateBanner()=>!cassetteDropStoreBuild&&widget.desktopPreview==null&&Platform.isWindows?UpdateBanner(key:_updateBannerKey,installedVersion:'0.1.9',busy:_mini.active||controller.pairing||controller.transfer!=null||controller.pending!=null||_quickStarting||(controller.rememberedPairing&&!controller.connected)):const SizedBox.shrink();
  bool _quickStarting=false;
  int _quickAttempt=0;
  String? _quickFailure;
  bool get _windowsUi=>widget.desktopPreview??Platform.isWindows;
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);controller.addListener(_changed);_mini.addListener(_miniChanged);if(_miniNative)WindowsMiniWindowApi.channel.setMethodCallHandler(_miniEvent);controller.initialize().then((_) {if(mounted){device.text=controller.localName;_changed();}});}
  Future<dynamic> _miniEvent(MethodCall call)async{
    if(!mounted)return null;
    if(call.method=='restored')_mini.nativeRestored();else if(call.method=='recoveryRequired')_mini.nativeRecoveryRequired();
    return null;
  }
  void _miniChanged(){if(mounted)setState((){});}
  void _changed(){if(mounted){
    final t=controller.transfer;
    if(t!=null&&t.id==_mini.transferId)_miniReceiving=t.direction=='recv';
    if(t==null&&_mini.active&&_mini.transferId!=null&&controller.cassettePercent==100){_miniVerifiedId=_mini.transferId;}
    else if(t!=null||controller.cassettePercent!=100){_miniVerifiedId=null;}
    _mini.syncTransfer(_miniVerifiedId??(t?.canceled==true?null:t?.id));
    if(t==null)_miniAttemptedId=null;
    _maybeAutoMini(t);setState((){});
  }}
  @override void didChangeAppLifecycleState(AppLifecycleState state){final animate=state==AppLifecycleState.resumed;if(mounted&&animate!=_animationForeground)setState(()=>_animationForeground=animate);controller.setForeground(state==AppLifecycleState.resumed||state==AppLifecycleState.inactive);}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);controller.removeListener(_changed);if(_miniNative)WindowsMiniWindowApi.channel.setMethodCallHandler(null);_mini.removeListener(_miniChanged);_mini.dispose();controller.dispose();device.dispose();_brandIntro.dispose();super.dispose();}
  Future<void> _run(Future<void> Function() work)async{try{await work();}catch(e){controller.error(e);if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}}
  Future<void> _choose()async{
    if(!controller.canSend)return;
    await _run(()async{
      final file=await FilePicker.pickFile();if(file==null)return;
      final path=file.path;
      if(path==null||path.isEmpty)throw StateError('Selected file is not available as a local path.');
      await controller.offerFile(File(path));
    });
  }
  Future<LanPairChoice?> _selectLanAddress(List<String> ips,{required String title,required String message,required String action,Map<String,String> labels=const {}})async{
    if(!mounted)return null;
    bool remember=false,futureAutoReceive=false;
    return showDialog<LanPairChoice>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:Text(title),
      content:ConstrainedBox(constraints:const BoxConstraints(maxWidth:320),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(message),const SizedBox(height:8),
        CheckboxListTile(contentPadding:EdgeInsets.zero,value:remember,onChanged:(value)=>update((){remember=value==true;if(!remember)futureAutoReceive=false;}),title:const Text('Remember this device'),subtitle:Text(controller.rememberedPeerName!=null?'Replaces the previous remembered device if both agree.':'Both devices must choose Remember.')),
        CheckboxListTile(contentPadding:EdgeInsets.zero,value:futureAutoReceive,onChanged:remember?(value)=>update(()=>futureAutoReceive=value==true):null,title:const Text('Auto-receive on future connections'),subtitle:const Text('Only from this verified remembered peer.')),
        const SizedBox(height:8),
        for(final ip in ips)Padding(padding:const EdgeInsets.only(bottom:8),child:FilledButton(onPressed:()=>Navigator.pop(ctx,LanPairChoice(ip,remember,remember&&futureAutoReceive)),child:Text(labels[ip]?.isNotEmpty==true?'$action • $ip  (${labels[ip]})':'$action • $ip'))),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))],
    )));
  }
  Future<void> _createQuick()async{
    if(_quickStarting)return;
    var attempt=_quickAttempt;int? ticket;
    try{
      ticket=await controller.beginExplicitPairing();if(ticket==null||!mounted)return;
      final labels=widget.lanAddressProvider==null?await availableLanIpv4Labels():<String,String>{for(final ip in await widget.lanAddressProvider!())ip:''};
      final ips=labels.keys.toList()..sort();
      if(ips.isEmpty)throw StateError('No private LAN IPv4 found. Join the same Wi-Fi and retry Quick Pair.');
      final choice=await _selectLanAddress(ips,title:'Create quick pair',message:'Choose the same Wi-Fi adapter. Creating this code allows auto-save from the verified scanned peer for this session only.',action:'Create & auto-save',labels:labels);
      if(choice==null||!mounted)return;
      attempt=++_quickAttempt;
      setState((){_quickStarting=true;_quickFailure=null;});
      await controller.createQuickInvite(choice.ip,autoSave:true,remember:choice.remember,futureAutoReceive:choice.futureAutoReceive);
      if(!mounted||attempt!=_quickAttempt)return;
      if(controller.quickToken==null)throw StateError(controller.detail.isNotEmpty?controller.detail:'Quick pair did not create a QR. Retry Quick Pair.');
      setState(()=>_quickStarting=false);
      await _showQuickQR();
    }catch(e){
      if(!mounted||attempt!=_quickAttempt)return;
      final message=e.toString().replaceFirst('Bad state: ','');
      setState((){_quickStarting=false;_quickFailure=message;});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));
    }finally{
      if(ticket!=null)controller.finishExplicitPairing(ticket);
      if(mounted&&attempt==_quickAttempt&&_quickStarting)setState(()=>_quickStarting=false);
    }
  }
  Future<void> _cancelQuick()async{
    ++_quickAttempt;
    if(mounted)setState((){_quickStarting=false;_quickFailure=null;});
    await _run(controller.disconnect);
  }
  Future<void> _showQuickQR()async{
    if(controller.rememberedPairing)return;
    final token=controller.quickToken;
    final expires=controller.quickExpiresAt;
    if(token==null||expires==null)return;
    final matrix=PairQrMatrix(token);
    await showDialog<void>(context:context,builder:(ctx){
      final size=MediaQuery.sizeOf(ctx);
      final side=math.max(0.0,math.min(248.0,math.min(size.width-56,size.height-190)));
      return Dialog(insetPadding:const EdgeInsets.all(12),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:352),child:SingleChildScrollView(child:Padding(padding:const EdgeInsets.all(16),child:AnimatedBuilder(animation:controller,builder:(context,_){
        final phase=controller.quickInviteState(token,expires);
        final active=phase==QuickInviteViewState.waiting;
        return Column(mainAxisSize:MainAxisSize.min,children:[
          Text('Quick pair',style:Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height:6),
          Text(switch(phase){QuickInviteViewState.waiting=>'Scan in CassetteDrop on Android, then confirm.',QuickInviteViewState.connecting=>'QR accepted. Finishing secure connection…',QuickInviteViewState.connected=>'Connected. Ready to share files.',QuickInviteViewState.expired=>'This QR expired. Create a new Quick Pair.',QuickInviteViewState.canceled=>'This invitation was canceled or did not complete. Create a fresh Quick Pair.'},textAlign:TextAlign.center),
          const SizedBox(height:12),
          if(active&&side>matrix.paddedCount*2)...[
            SizedBox(width:side,height:side,child:PairQrView(matrix:matrix)),
            SizedBox(height:8),Text('Expires at ${TimeOfDay.fromDateTime(expires.toLocal()).format(ctx)}',style:TextStyle(color:teal)),
            const Text('Same Wi-Fi • auto-save until disconnect',textAlign:TextAlign.center,style:TextStyle(fontSize:12)),
          ],
          const SizedBox(height:12),
          Wrap(spacing:12,children:[
            FilledButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
            if(active||phase==QuickInviteViewState.connecting)TextButton(onPressed:(){Navigator.pop(ctx);_cancelQuick();},child:const Text('Cancel invite')),
          ]),
        ]);
      })))));
    });
  }
  List<Widget> _trustControls(){
    if(!controller.connected)return const [];
    if(controller.quickPairMode){
      if(!controller.quickPairAuthenticated)return [Divider(),Text('Finishing secure pairing…',style:TextStyle(color:teal))];
      return [
        const Divider(),
        Text(controller.trustedAutoSave?(controller.autoSaveQuotaAvailable?'Auto-save on • this session only':'Auto-save limit reached • review incoming files'):'Auto-save off • review incoming files',style:TextStyle(color:teal,fontWeight:FontWeight.w600)),
        if(controller.trustedAutoSave)TextButton(onPressed:()=>controller.trustForSession(false),child:const Text('Turn off auto-save')),
      ];
    }
    return const [];
  }
  Widget panel({required Widget child})=>Padding(padding:const EdgeInsets.only(bottom:10),child:Material(color:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18),side:BorderSide(color:border)),clipBehavior:Clip.antiAlias,child:Padding(padding:const EdgeInsets.all(14),child:child)));
  Widget statusChip()=>Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:7),decoration:BoxDecoration(color:controller.connected?palette.connectedChip:palette.disconnectedChip,borderRadius:BorderRadius.circular(24)),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:168),child:Text(controller.status,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:controller.connected?palette.success:palette.muted,fontSize:12,fontWeight:FontWeight.w600))));
  Future<void> _enterMini()async{
    final t=controller.transfer;
    if(!_windowsUi||!_miniEnabled||t==null||!t.payloadMoving)return;
    _miniAttemptedId=t.id;_miniReceiving=t.direction=='recv';_miniVerifiedId=null;
    final ok=await _mini.enter(t.id,reduceMotion:MediaQuery.disableAnimationsOf(context));
    if(mounted&&!ok&&_mini.phase==MiniModePhase.normal&&_mini.error!=null)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(_mini.error!)));
  }
  Widget _miniSurface(){
    final transfer=controller.transfer;
    final live=transfer!=null&&transfer.id==_mini.transferId&&!transfer.canceled&&_mini.phase!=MiniModePhase.recovery?transfer:null;
    final verified=_miniVerifiedId!=null&&_miniVerifiedId==_mini.transferId&&controller.cassettePercent==100&&transfer==null&&_mini.phase!=MiniModePhase.recovery;
    final view=live!=null?MiniTransferView(receiving:live.direction=='recv',fraction:live.progress,speed:live.speed,finalizing:live.finalizing,payloadMoving:live.payloadMoving)
      :verified?MiniTransferView(receiving:_miniReceiving,fraction:1,speed:'',finalizing:false,payloadMoving:false,verified:true):null;
    final content=CassetteMiniPill(
      transfer:view,pinned:_mini.pinned,restoreMessage:view==null?(_mini.error??'Restoring…'):null,
      onRestore:()=>_mini.restore(userInitiated:true),
      onTogglePin:live!=null&&_mini.phase==MiniModePhase.mini&&!_mini.pinBusy?()=>_mini.togglePin():null,
      onCancel:live!=null?()=>_run(controller.cancel):null,
    );
    return Scaffold(backgroundColor:Colors.transparent,body:LayoutBuilder(builder:(context,box){
      // Keep the actual cassette visible throughout native resize, not an
      // intermediate full Share layout. Fit the same aspect without reflow.
      // At the native final size fill the exact client/region including stroke.
      if(box.maxWidth<=400&&box.maxHeight<=200&&box.maxHeight>0&&
          (box.maxWidth/box.maxHeight-202/96).abs()<.04)return SizedBox.expand(child:content);
      final width=math.min(box.maxWidth,box.maxHeight*202/96);
      return Center(child:SizedBox(width:width,height:width*96/202,child:content));
    }));
  }
  @override Widget build(BuildContext context){
    return LayoutBuilder(builder:(context,box){
      if(_mini.active)return _miniSurface();
      final desktop=(widget.desktopPreview??Platform.isWindows)&&box.maxWidth>=800;
      final tabs=const [NavigationDestination(icon:Icon(Icons.swap_horiz),label:'Share'),NavigationDestination(icon:Icon(Icons.history),label:'History'),NavigationDestination(icon:Icon(Icons.info_outline),label:'Credits'),NavigationDestination(icon:Icon(Icons.settings_outlined),label:'Settings')];
      if(!desktop)return Scaffold(appBar:AppBar(backgroundColor:dark,title:Row(children:[_brandLogo(28),SizedBox(width:8),const Flexible(child:Text('CassetteDrop',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.w800)))]),actions:[Padding(padding:const EdgeInsets.only(right:12),child:Center(child:statusChip()))]),body:SafeArea(child:Column(children:[_updateBanner(),Expanded(child:IndexedStack(index:tab,children:[_share(),_history(),_credits(),_settings()]))])),bottomNavigationBar:NavigationBar(height:64,backgroundColor:palette.nav,selectedIndex:tab,onDestinationSelected:(i)=>setState(()=>tab=i),destinations:tabs));
      // At 125% DPI the same outer Windows footprint has only ~934 logical
      // pixels. Keep the two transfer panels, but let navigation wrap instead of
      // forcing a wide segmented control between the full logo and status.
      final compactHeader=box.maxWidth<1200||MediaQuery.textScalerOf(context).scale(14)>15.5;
      final brand=Row(mainAxisSize:MainAxisSize.min,children:[
        _brandLogo(30),const SizedBox(width:8),const Text('CassetteDrop',style:TextStyle(fontWeight:FontWeight.w800,fontSize:20)),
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
        Divider(height:1,color:border),
        _updateBanner(),
        Expanded(child:IndexedStack(index:tab,children:[_share(desktop:true),_history(),_credits(),_settings()])),
        Divider(height:1,color:border),Padding(padding:EdgeInsets.symmetric(vertical:8,horizontal:24),child:SizedBox(width:double.infinity,child:Wrap(alignment:WrapAlignment.spaceBetween,spacing:12,runSpacing:4,children:[Text('CassetteDrop © 2026 Bhopendra Singh Gautam',style:TextStyle(color:palette.muted,fontSize:12))]))),
      ])));
    });
  }
  Widget _share({bool desktop=false}){
    final t=controller.transfer,pending=controller.pending;
    final quickNotice=_quickFailure??((controller.detail.toLowerCase().contains('quick pair')||controller.detail.toLowerCase().contains('quick-pair'))?controller.detail:null);
    final busy=_quickStarting||controller.receiveFolderBusy||!controller.canStartExplicitPairing;
    final panels=<Widget>[
      panel(child:Column(children:[
        SizedBox(height:118,width:220,child:CassetteDeck(active:tab==0&&_animationForeground&&controller.animateCassette,percent:controller.cassettePercent)),
        const SizedBox(height:8),Text('Direct file transfer',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold)),
        const SizedBox(height:12),ConstrainedBox(constraints:const BoxConstraints(maxWidth:240),child:SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:controller.canSend?_choose:null,icon:const Icon(Icons.folder_open),label:const Text('Choose files')))),
        if(!controller.canSend)Padding(padding:EdgeInsets.only(top:6),child:Text('Pair with a device before selecting a file.',style:TextStyle(fontSize:12,color:palette.muted))),
        if(_windowsUi&&_miniEnabled&&t?.payloadMoving==true)Padding(padding:const EdgeInsets.only(top:8),child:OutlinedButton.icon(onPressed:_mini.active?null:_enterMini,icon:const Icon(Icons.picture_in_picture_alt_outlined),label:const Text('Mini Mode'))),
      ])),
      panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('PAIR A DEVICE',style:TextStyle(color:teal,fontSize:12,fontWeight:FontWeight.bold,letterSpacing:1.1)),
        const SizedBox(height:8),Text(controller.peer.isEmpty?'No paired device':controller.peer,style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
        const SizedBox(height:10),
        if(_windowsUi)...[
          Text('Quick pair on the same Wi-Fi • session auto-save.',style:TextStyle(color:palette.muted,fontSize:12)),
          const SizedBox(height:8),
          Wrap(spacing:8,runSpacing:6,children:[
            FilledButton.icon(onPressed:busy?null:_createQuick,icon:_quickStarting?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.qr_code),label:Text(_quickStarting?'Preparing…':'Quick pair')),
            if(controller.quickToken!=null&&!controller.rememberedPairing)FilledButton.tonalIcon(onPressed:_showQuickQR,icon:const Icon(Icons.qr_code),label:const Text('Show quick-pair QR')),
            if(_quickStarting)TextButton(onPressed:_cancelQuick,child:const Text('Cancel setup')),
          ]),
          if(_quickStarting)Padding(padding:const EdgeInsets.only(top:6),child:Semantics(liveRegion:true,child:Text(controller.pairing?controller.status:'Preparing the selected LAN address…',style:TextStyle(color:teal,fontSize:12)))),
          if(quickNotice!=null&&!_quickStarting)Padding(padding:const EdgeInsets.only(top:8),child:Semantics(liveRegion:true,child:Text(quickNotice,style:TextStyle(color:_quickFailure!=null?palette.warning:teal,fontSize:13)))),
        ],
        if(!_quickStarting&&(controller.role!=null||controller.connected||controller.rememberedPairing||controller.rememberedDiscoveryRunning))TextButton(onPressed:t?.finalizing==true?null:()=>_run(controller.disconnect),child:Text(controller.connected?'Disconnect':controller.rememberedDiscoveryRunning?'Cancel reconnect':'Cancel pairing')),
        ..._trustControls(),
        if(controller.rememberStatus.isNotEmpty)Padding(padding:const EdgeInsets.only(top:4),child:Text(controller.rememberStatus,style:TextStyle(color:palette.muted,fontSize:12))),
      ])),
      if(pending!=null)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('INCOMING FILE',style:TextStyle(color:teal,fontWeight:FontWeight.bold)),SizedBox(height:8),Text(pending.name,style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),Text(sizeText(pending.size)+' • From '+controller.peer),SizedBox(height:12),Wrap(spacing:8,children:[FilledButton(onPressed:controller.receiveFolderBusy||_incomingReview?null:_acceptIncoming,child:Text('Accept & save')),OutlinedButton(onPressed:()=>_run(controller.reject),child:Text('Reject'))])])),
      if(t!=null)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t.finalizing?'SAVING VERIFIED FILE':t.direction=='send'?'SENDING':'RECEIVING',style:TextStyle(color:teal)),Text(t.name,style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),SizedBox(height:9),LinearProgressIndicator(value:t.progress),SizedBox(height:8),Text(sizeText(t.done)+' / '+sizeText(t.size)+' • '+t.speed),TextButton.icon(onPressed:t.finalizing?null:()=>_run(controller.cancel),icon:Icon(Icons.close),label:Text(t.finalizing?'Saving…':'Cancel transfer'))])),
      if(controller.detail.isNotEmpty&&controller.detail!=quickNotice)panel(child:Row(children:[Icon(Icons.info_outline,color:teal),SizedBox(width:10),Expanded(child:Text(controller.detail))])),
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
    if(controller.history.isEmpty)Center(child:Padding(padding:EdgeInsets.all(30),child:Text('No transfers yet.',style:TextStyle(color:palette.muted)))),
    for(final h in controller.history)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Icon(h.direction=='send'?Icons.upload:Icons.download,color:teal),SizedBox(width:10),Expanded(child:Text(h.name,style:TextStyle(fontWeight:FontWeight.bold))),Text(h.status,style:TextStyle(color:h.status=='Verified'?palette.success:palette.warning))]),Text(sizeText(h.size)+' • '+h.peer),if(h.location.isNotEmpty)Text(h.location,style:TextStyle(color:palette.muted)),if(h.privatePath!=null)TextButton.icon(onPressed:()=>_run(()=>controller.exportHistory(h)),icon:Icon(Icons.download),label:Text('Export to Downloads'))])),
    if(controller.detail.isNotEmpty)Text(controller.detail,style:TextStyle(color:palette.muted)),
  ]);
  Future<void> _showNotices() async {
    String notices;
    try { notices=await rootBundle.loadString('assets/third_party_notices.txt'); }
    catch (_) { notices='Third-party notices are unavailable in this build. Open-source licenses remain available in Credits.'; }
    if(!mounted)return;
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Third-party notices'),content:ConstrainedBox(constraints:const BoxConstraints(maxWidth:560,maxHeight:460),child:SingleChildScrollView(child:SelectableText(notices))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
  }
  Future<void> _showMitLicense() async {
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('CassetteDrop MIT license'),content:ConstrainedBox(constraints:const BoxConstraints(maxWidth:560,maxHeight:460),child:const SingleChildScrollView(child:SelectableText(r'''MIT License

Copyright (c) 2026 Bhopendra Singh Gautam

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
'''))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
  }
  Widget _creditLink(String label,String url)=>Padding(padding:const EdgeInsets.only(top:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(label,style:TextStyle(color:teal,fontSize:12)),
    Row(children:[Expanded(child:SelectableText(url)),IconButton(tooltip:'Copy $label',icon:const Icon(Icons.copy),onPressed:()async{await Clipboard.setData(ClipboardData(text:url));if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$label copied')));})]),
  ]));
  Widget _credits()=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Credits & About',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),const SizedBox(height:16),
    panel(child:Column(children:[
      Image.asset('assets/cassette-logo.png',width:72,height:72),const SizedBox(height:12),
      const Text('CassetteDrop',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
      Text('Version 0.1.9 • Native Windows',style:TextStyle(color:palette.muted)),
      const SizedBox(height:8),const Text('© 2026 Bhopendra Singh Gautam',textAlign:TextAlign.center),
      Text('Encrypted device-to-device transfers',textAlign:TextAlign.center,style:TextStyle(fontWeight:FontWeight.w700,color:teal)),
      const Text('Transferred files are not uploaded to CassetteDrop servers.',textAlign:TextAlign.center),
      Text('Open-source project • MIT license',style:TextStyle(color:teal)),
      _creditLink('Website','https://cassettedrop.vercel.app/'),
      _creditLink('Source code','https://github.com/bsgautam/cassettedrop'),
    ])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('CONNECTION & FILE LIMITS',style:TextStyle(color:teal)),SizedBox(height:8),Text('Files travel directly over an encrypted WebRTC data channel. Each file is checked with a SHA-256 integrity chain before saving. Native preview limit: 2 GiB per file. No server stores files. Quick Pair grants auto-save only to the verified peer for this session. Auto-save is capped at 4 GiB and 64 files per session, then review is required.')])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('PRIVACY',style:TextStyle(color:teal)),const SizedBox(height:8),
      const Text('Files move directly between paired devices. CassetteDrop does not upload transferred files to its own server. Quick Pair uses the same local network; legacy manual WebRTC code uses Google STUN to discover network addresses.'),
      const SizedBox(height:8),
      const Text('Your device name, appearance settings and local folder selection and transfer history (file names, size, peer name, direction, time, result and save location) stay on the device. Optional remembered-device credentials are stored in encrypted OS-backed storage. You control future automatic receiving and can Forget device or clear History in the app.'),
      const SizedBox(height:8),
      const Text(cassetteDropStoreBuild?'You choose files through the OS file picker. Received files are saved only after integrity checks. Microsoft Store manages updates for this distribution; CassetteDrop does not check or download standalone installers.':'You choose files through the OS file picker. Received files are saved only after integrity checks. Windows checks official HTTPS release metadata when the updater is active; downloading an installer requires your click.'),
      _creditLink('CassetteDrop privacy notice (website)','https://cassettedrop.vercel.app/privacy/'),
    ])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('LICENSES',style:TextStyle(color:teal)),TextButton(onPressed:_showMitLicense,child:Text('CassetteDrop MIT license')),TextButton(onPressed:()=>showLicensePage(context:context,applicationName:'CassetteDrop',applicationVersion:'0.1.9',applicationLegalese:'Copyright (c) 2026 Bhopendra Singh Gautam'),child:Text('Open-source licenses')),TextButton(onPressed:_showNotices,child:Text('Third-party notices'))])),
    Text('Direct peer-to-peer design • Keep both apps open and on the same Wi-Fi for Quick Pair. No relay or file server is used.',style:TextStyle(color:palette.muted,fontSize:12)),
  ]);
  Future<void> _acceptIncoming() async {
    if(_incomingReview||controller.receiveFolderBusy)return;
    final offer=controller.pending;
    if(offer==null)return;
    setState(()=>_incomingReview=true);
    try{
      final folder=await controller.refreshReceiveFolder();
      if(!mounted||!identical(offer,controller.pending))return;
      if(folder.selected&&folder.valid&&folder.unknownDestination){
        final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Confirm custom folder'),content:Text('Save '+offer.name+' ('+sizeText(offer.size)+') to '+folder.location+'? Free space or file size capability cannot be confirmed. The app checks the file and may keep a verified private recovery copy if export fails. This approval is only for this file.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Accept & save'))]));
        if(yes!=true||!mounted||!identical(offer,controller.pending))return;
        await _run(()=>controller.accept(confirmedOfferId:offer.id,confirmedFolderGeneration:folder.generation));
      }else{await _run(controller.accept);}
    }finally{if(mounted)setState(()=>_incomingReview=false);}
  }
  Widget _receiveLocationPanel(){
    final folder=controller.receiveFolder,canChange=controller.canChangeReceiveFolder;
    return panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('SAVE LOCATION',style:TextStyle(color:teal)),const SizedBox(height:8),
      Text(!folder.valid?folder.location:!folder.selected&&!controller.exportToDownloads?'App-private storage':folder.location,style:const TextStyle(fontWeight:FontWeight.w600)),
      if(!folder.valid)Text('Choose again or explicitly reset to Downloads.',style:TextStyle(color:palette.warning)),
      if(folder.selected&&folder.valid&&folder.unknownDestination)Text('Custom folder capacity cannot be verified; each file needs your approval.',style:TextStyle(color:palette.muted)),
      const SizedBox(height:8),
      Wrap(spacing:8,runSpacing:8,children:[
        FilledButton.icon(onPressed:canChange?()=>_run(()=>controller.changeReceiveFolder()):null,icon:const Icon(Icons.folder_open),label:const Text('Choose folder')),
        OutlinedButton(onPressed:canChange?()=>_run(()=>controller.changeReceiveFolder(reset:true)):null,child:const Text('Reset to Downloads')),
      ]),
      if(!folder.selected&&folder.valid)SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Save to Downloads by default'),subtitle:const Text('Turn off to keep files in app-private storage.'),value:controller.exportToDownloads,onChanged:canChange?(v)=>setState(()=>controller.exportToDownloads=v):null),
      const SizedBox(height:6),Text('A failed custom-folder export is not a completed transfer. A verified private recovery copy may be retained instead and shown in History. No automatic save to another public folder.',style:TextStyle(color:palette.muted,fontSize:12)),
    ]));
  }
  Widget _settings()=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Settings',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),const SizedBox(height:16),
    panel(child:const AppearancePanel()),
    if(_windowsUi&&AppearanceScope.maybeOf(context)!=null)panel(child:SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Enable Mini Mode'),subtitle:const Text('Automatically shrink to the cassette during an active transfer. Restore or pin at any time.'),value:_miniEnabled,onChanged:(enabled){final appearance=AppearanceScope.maybeOf(context);if(appearance!=null)appearance.set(appearance.settings.copyWith(miniModeEnabled:enabled));})),
    _receiveLocationPanel(),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('DEVICE IDENTITY',style:TextStyle(color:teal)),SizedBox(height:10),TextField(controller:device,maxLength:50,decoration:const InputDecoration(labelText:'Device name'),onSubmitted:controller.setName),FilledButton(onPressed:(){controller.setName(device.text);FocusManager.instance.primaryFocus?.unfocus();},child:Text('Save name'))])),
    panel(child:Column(children:[
      if(Platform.isAndroid)SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Transfer notifications'),subtitle:const Text('Privacy-safe incoming and complete alerts. Permission is requested only when enabled.'),value:controller.notifications,onChanged:(v)=>_run(()=>controller.setNotifications(v))),
    ])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('CONNECTION DIAGNOSTICS',style:TextStyle(color:teal)),const SizedBox(height:8),
      Text(controller.connectionDiagnosticsStatus,style:const TextStyle(fontWeight:FontWeight.w600)),
      Text('Local session stages only. No device names, IPs, pairing codes, file names or secrets. Nothing is sent automatically.',style:TextStyle(color:palette.muted,fontSize:12)),
      const SizedBox(height:8),OutlinedButton.icon(onPressed:()async{await Clipboard.setData(ClipboardData(text:controller.copyableConnectionDiagnostics()));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Connection diagnostics copied')));},icon:const Icon(Icons.copy),label:const Text('Copy connection diagnostics')),
    ])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('REMEMBERED DEVICE',style:TextStyle(color:teal)),
      const SizedBox(height:8),
      Text(controller.rememberedPeerName??'No remembered device'),
      if(controller.rememberedPeerName!=null)Text(controller.rememberedAutoReceive?'Future auto-receive allowed':'Future incoming files require approval.',style:TextStyle(color:palette.muted)),
      if(controller.rememberStatus.isNotEmpty)Padding(padding:const EdgeInsets.only(top:6),child:Text(controller.rememberStatus,style:TextStyle(color:palette.muted,fontSize:12))),
      const SizedBox(height:8),
      if(controller.rememberedPeerName!=null)Wrap(spacing:8,runSpacing:6,children:[
        OutlinedButton(onPressed:controller.canRequestRememberedReconnect&&!controller.rememberedDiscoveryRunning?()=>_run(controller.requestRememberedReconnect):null,child:const Text('Reconnect remembered device')),
        TextButton(onPressed:()async{final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Forget remembered device?'),content:const Text('Revokes future automatic discovery and receive permission. Current files are not deleted.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Forget'))]));if(yes==true)await _run(controller.forgetRememberedDevice);},child:const Text('Forget device')),
      ]),
    ])),
  ]);
}
class ScanPage extends StatefulWidget{const ScanPage({super.key});@override State<ScanPage> createState()=>_ScanPageState();}
class _ScanPageState extends State<ScanPage>{
  bool detected=false,_expiredCandidate=false;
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
    for(final candidate in candidates){try{final raw=candidate.trim();if(!raw.startsWith('CDLAN1.'))continue;LanPairingClient.inspect(raw);return raw;}on LanPairingException catch(error){if(error.message.contains('expired'))_expiredCandidate=true;}catch(_){}}
    return null;
  }
  void _found(BarcodeCapture capture){
    if(detected||!mounted||capture.barcodes.isEmpty)return;
    _expiredCandidate=false;
    for(final barcode in capture.barcodes){
      final raw=_validated(barcode);
      if(raw!=null){detected=true;Navigator.of(context).pop(raw);return;}
    }
    final msg=_expiredCandidate?'This Quick Pair QR expired. Create a fresh QR on Windows.':'Unsupported QR. Create a new Quick Pair code on Windows and scan it.';
    if(feedback!=msg)setState(()=>feedback=msg);
  }
  @override void dispose(){camera.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Scan private QR')),body:SafeArea(child:Column(children:[
    Expanded(child:MobileScanner(controller:camera,fit:BoxFit.contain,tapToFocus:true,onDetect:_found,onDetectError:(_,__) {if(mounted&&!detected)setState(()=>feedback='Camera scanner could not decode the frame. Tap to focus and retry Quick Pair.');},errorBuilder:(_,e)=>const Center(child:Padding(padding:EdgeInsets.all(20),child:Text('Camera unavailable or permission denied. Allow camera access and retry Quick Pair.'))))),
    Padding(padding:const EdgeInsets.all(16),child:Text(feedback,textAlign:TextAlign.center)),
    Padding(padding:const EdgeInsets.only(bottom:12),child:OutlinedButton.icon(onPressed:()=>Navigator.of(context).pop(),icon:const Icon(Icons.arrow_back),label:const Text('Back to Share'))),
  ])));
}
/// A tiny brand-only intro. The app is visible and interactive on its first
/// frame; the animation never gates startup or a network operation.
class StartupCassetteLogo extends StatelessWidget {
  final Animation<double> progress;final double size;
  const StartupCassetteLogo({super.key,required this.progress,required this.size});
  @override Widget build(BuildContext context)=>AnimatedBuilder(
    animation:progress,
    child:Image.asset('assets/cassette-logo.png',width:size,height:size),
    builder:(context,child){
      final t=MediaQuery.disableAnimationsOf(context)?1.0:Curves.easeOut.transform(progress.value);
      return Opacity(opacity:.84+.16*t,child:Transform.scale(scale:.97+.03*t,child:child));
    },
  );
}
/// Only the cassette paint surface ticks. Layout and peer controls never
/// rebuild on the animation frame. Reduced-motion preference stops the ticker.
