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
import 'update_banner.dart';

const teal=Color(0xff9cefe4),dark=Color(0xff0a1524),surface=Color(0xff122539),border=Color(0xff29475e);
void main(){WidgetsFlutterBinding.ensureInitialized();runApp(const CassetteDropApp());}
class CassetteDropApp extends StatelessWidget{
  const CassetteDropApp({super.key});
  @override Widget build(BuildContext context)=>MaterialApp(debugShowCheckedModeBanner:false,title:'CassetteDrop',theme:ThemeData(useMaterial3:true,brightness:Brightness.dark,colorScheme:ColorScheme.fromSeed(seedColor:teal,brightness:Brightness.dark,surface:surface),scaffoldBackgroundColor:dark,inputDecorationTheme:const InputDecorationTheme(border:OutlineInputBorder())),home:const Home());
}
class LanPairChoice {
  final String ip;final bool remember,futureAutoReceive;
  const LanPairChoice(this.ip,this.remember,this.futureAutoReceive);
}
class Home extends StatefulWidget{
  final bool? desktopPreview;
  final TransferController? controllerOverride;
  final Future<List<String>> Function()? lanAddressProvider;
  const Home({super.key,this.desktopPreview,this.controllerOverride,this.lanAddressProvider});
  @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home> with WidgetsBindingObserver{
  late final controller=widget.controllerOverride??TransferController();final device=TextEditingController();
  int tab=0;
  bool _animationForeground=true;
  final _updateBannerKey=GlobalKey();
  Widget _updateBanner()=>widget.desktopPreview==null&&Platform.isWindows?UpdateBanner(key:_updateBannerKey,installedVersion:'0.1.7',busy:controller.pairing||controller.transfer!=null||controller.pending!=null||_quickStarting||(controller.rememberedPairing&&!controller.connected)):const SizedBox.shrink();
  bool _quickStarting=false;
  int _quickAttempt=0;
  String? _quickFailure;
  bool get _windowsUi=>widget.desktopPreview??Platform.isWindows;
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);controller.addListener(_changed);controller.initialize().then((_) {if(mounted)device.text=controller.localName;});}
  void _changed(){if(mounted)setState((){});}
  @override void didChangeAppLifecycleState(AppLifecycleState state){final animate=state==AppLifecycleState.resumed;if(mounted&&animate!=_animationForeground)setState(()=>_animationForeground=animate);controller.setForeground(state==AppLifecycleState.resumed||state==AppLifecycleState.inactive);}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);controller.removeListener(_changed);controller.dispose();device.dispose();super.dispose();}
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
            const SizedBox(height:8),Text('Expires at ${TimeOfDay.fromDateTime(expires.toLocal()).format(ctx)}',style:const TextStyle(color:teal)),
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
      if(!controller.quickPairAuthenticated)return const [Divider(),Text('Finishing secure pairing…',style:TextStyle(color:teal))];
      return [
        const Divider(),
        Text(controller.trustedAutoSave?(controller.autoSaveQuotaAvailable?'Auto-save on • this session only':'Auto-save limit reached • review incoming files'):'Auto-save off • review incoming files',style:const TextStyle(color:teal,fontWeight:FontWeight.w600)),
        if(controller.trustedAutoSave)TextButton(onPressed:()=>controller.trustForSession(false),child:const Text('Turn off auto-save')),
      ];
    }
    return const [];
  }
  Widget panel({required Widget child})=>Padding(padding:const EdgeInsets.only(bottom:10),child:Material(color:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18),side:const BorderSide(color:border)),clipBehavior:Clip.antiAlias,child:Padding(padding:const EdgeInsets.all(14),child:child)));
  Widget statusChip()=>Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:7),decoration:BoxDecoration(color:controller.connected?const Color(0xff164039):const Color(0xff1b344b),borderRadius:BorderRadius.circular(24)),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:168),child:Text(controller.status,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:controller.connected?teal:Colors.white70,fontSize:12,fontWeight:FontWeight.w600))));
  @override Widget build(BuildContext context){
    return LayoutBuilder(builder:(context,box){
      final desktop=(widget.desktopPreview??Platform.isWindows)&&box.maxWidth>=800;
      final tabs=const [NavigationDestination(icon:Icon(Icons.swap_horiz),label:'Share'),NavigationDestination(icon:Icon(Icons.history),label:'History'),NavigationDestination(icon:Icon(Icons.info_outline),label:'Credits'),NavigationDestination(icon:Icon(Icons.settings_outlined),label:'Settings')];
      if(!desktop)return Scaffold(appBar:AppBar(backgroundColor:dark,title:Row(children:[Image.asset('assets/cassette-logo.png',width:28,height:28),const SizedBox(width:8),const Flexible(child:Text('CassetteDrop',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.w800)))]),actions:[Padding(padding:const EdgeInsets.only(right:12),child:Center(child:statusChip()))]),body:SafeArea(child:Column(children:[_updateBanner(),Expanded(child:IndexedStack(index:tab,children:[_share(),_history(),_credits(),_settings()]))])),bottomNavigationBar:NavigationBar(height:64,backgroundColor:const Color(0xff101e2f),selectedIndex:tab,onDestinationSelected:(i)=>setState(()=>tab=i),destinations:tabs));
      // At 125% DPI the same outer Windows footprint has only ~934 logical
      // pixels. Keep the two transfer panels, but let navigation wrap instead of
      // forcing a wide segmented control between the full logo and status.
      final compactHeader=box.maxWidth<1200||MediaQuery.textScalerOf(context).scale(14)>15.5;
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
        _updateBanner(),
        Expanded(child:IndexedStack(index:tab,children:[_share(desktop:true),_history(),_credits(),_settings()])),
        const Divider(height:1,color:border),const Padding(padding:EdgeInsets.symmetric(vertical:8,horizontal:24),child:SizedBox(width:double.infinity,child:Wrap(alignment:WrapAlignment.spaceBetween,spacing:12,runSpacing:4,children:[Text('CassetteDrop © 2026 Bhopendra Singh Gautam',style:TextStyle(color:Colors.white60,fontSize:12))]))),
      ])));
    });
  }
  Widget _share({bool desktop=false}){
    final t=controller.transfer,pending=controller.pending;
    final quickNotice=_quickFailure??((controller.detail.toLowerCase().contains('quick pair')||controller.detail.toLowerCase().contains('quick-pair'))?controller.detail:null);
    final busy=_quickStarting||!controller.canStartExplicitPairing;
    final panels=<Widget>[
      panel(child:Column(children:[
        SizedBox(height:118,width:220,child:CassetteDeck(active:tab==0&&_animationForeground&&controller.animateCassette,percent:controller.cassettePercent)),
        const SizedBox(height:8),Text('Direct file transfer',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold)),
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
            if(controller.quickToken!=null&&!controller.rememberedPairing)FilledButton.tonalIcon(onPressed:_showQuickQR,icon:const Icon(Icons.qr_code),label:const Text('Show quick-pair QR')),
            if(_quickStarting)TextButton(onPressed:_cancelQuick,child:const Text('Cancel setup')),
          ]),
          if(_quickStarting)Padding(padding:const EdgeInsets.only(top:6),child:Semantics(liveRegion:true,child:Text(controller.pairing?controller.status:'Preparing the selected LAN address…',style:const TextStyle(color:teal,fontSize:12)))),
          if(quickNotice!=null&&!_quickStarting)Padding(padding:const EdgeInsets.only(top:8),child:Semantics(liveRegion:true,child:Text(quickNotice,style:TextStyle(color:_quickFailure!=null?Colors.orangeAccent:teal,fontSize:13)))),
        ],
        if(!_quickStarting&&(controller.role!=null||controller.connected||controller.rememberedPairing||controller.rememberedDiscoveryRunning))TextButton(onPressed:t?.finalizing==true?null:()=>_run(controller.disconnect),child:Text(controller.connected?'Disconnect':controller.rememberedDiscoveryRunning?'Cancel reconnect':'Cancel pairing')),
        ..._trustControls(),
        if(controller.rememberStatus.isNotEmpty)Padding(padding:const EdgeInsets.only(top:4),child:Text(controller.rememberStatus,style:const TextStyle(color:Colors.white60,fontSize:12))),
      ])),
      if(pending!=null)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('INCOMING FILE',style:TextStyle(color:teal,fontWeight:FontWeight.bold)),const SizedBox(height:8),Text(pending.name,style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold)),Text(sizeText(pending.size)+' • From '+controller.peer),const SizedBox(height:12),Wrap(spacing:8,children:[FilledButton(onPressed:()=>_run(controller.accept),child:const Text('Accept & save')),OutlinedButton(onPressed:()=>_run(controller.reject),child:const Text('Reject'))])])),
      if(t!=null)panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(t.finalizing?'SAVING VERIFIED FILE':t.direction=='send'?'SENDING':'RECEIVING',style:const TextStyle(color:teal)),Text(t.name,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:18)),const SizedBox(height:9),LinearProgressIndicator(value:t.progress),const SizedBox(height:8),Text(sizeText(t.done)+' / '+sizeText(t.size)+' • '+t.speed),TextButton.icon(onPressed:t.finalizing?null:()=>_run(controller.cancel),icon:const Icon(Icons.close),label:Text(t.finalizing?'Saving…':'Cancel transfer'))])),
      if(controller.detail.isNotEmpty&&controller.detail!=quickNotice)panel(child:Row(children:[const Icon(Icons.info_outline,color:teal),const SizedBox(width:10),Expanded(child:Text(controller.detail))])),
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
    Text(label,style:const TextStyle(color:teal,fontSize:12)),
    Row(children:[Expanded(child:SelectableText(url)),IconButton(tooltip:'Copy $label',icon:const Icon(Icons.copy),onPressed:()async{await Clipboard.setData(ClipboardData(text:url));if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$label copied')));})]),
  ]));
  Widget _credits()=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Credits & About',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),const SizedBox(height:16),
    panel(child:Column(children:[
      Image.asset('assets/cassette-logo.png',width:72,height:72),const SizedBox(height:12),
      const Text('CassetteDrop',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
      const Text('Version 0.1.7 • Native Windows',style:TextStyle(color:Colors.white60)),
      const SizedBox(height:8),const Text('© 2026 Bhopendra Singh Gautam',textAlign:TextAlign.center),
      const Text('Encrypted device-to-device transfers',textAlign:TextAlign.center,style:TextStyle(fontWeight:FontWeight.w700,color:teal)),
      const Text('Transferred files are not uploaded to CassetteDrop servers.',textAlign:TextAlign.center),
      const Text('Open-source project • MIT license',style:TextStyle(color:teal)),
      _creditLink('Website','https://cassettedrop.vercel.app/'),
      _creditLink('Source code','https://github.com/bsgautam/cassettedrop'),
    ])),
    panel(child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('CONNECTION & FILE LIMITS',style:TextStyle(color:teal)),SizedBox(height:8),Text('Files travel directly over an encrypted WebRTC data channel. Each file is checked with a SHA-256 integrity chain before saving. Native preview limit: 2 GiB per file. No server stores files. Quick Pair grants auto-save only to the verified peer for this session. Auto-save is capped at 4 GiB and 64 files per session, then review is required.')])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('LICENSES',style:TextStyle(color:teal)),TextButton(onPressed:_showMitLicense,child:const Text('CassetteDrop MIT license')),TextButton(onPressed:()=>showLicensePage(context:context,applicationName:'CassetteDrop',applicationVersion:'0.1.7',applicationLegalese:'Copyright (c) 2026 Bhopendra Singh Gautam'),child:const Text('Open-source licenses')),TextButton(onPressed:_showNotices,child:const Text('Third-party notices'))])),
    const Text('Direct peer-to-peer design • Keep both apps open and on the same Wi-Fi for Quick Pair. No relay or file server is used.',style:TextStyle(color:Colors.white60,fontSize:12)),
  ]);
  Widget _settings()=>ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Settings',style:TextStyle(fontSize:24,fontWeight:FontWeight.bold)),const SizedBox(height:16),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('DEVICE IDENTITY',style:TextStyle(color:teal)),const SizedBox(height:10),TextField(controller:device,maxLength:50,decoration:const InputDecoration(labelText:'Device name'),onSubmitted:controller.setName),FilledButton(onPressed:(){controller.setName(device.text);FocusManager.instance.primaryFocus?.unfocus();},child:const Text('Save name'))])),
    panel(child:Column(children:[
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Save to Downloads'),subtitle:const Text('When supported, save verified incoming files to Downloads. Otherwise keep a private copy.'),value:controller.exportToDownloads,onChanged:(v)=>setState(()=>controller.exportToDownloads=v)),
      if(Platform.isAndroid)SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Transfer notifications'),subtitle:const Text('Privacy-safe incoming and complete alerts. Permission is requested only when enabled.'),value:controller.notifications,onChanged:(v)=>_run(()=>controller.setNotifications(v))),
    ])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('CONNECTION DIAGNOSTICS',style:TextStyle(color:teal)),const SizedBox(height:8),
      Text(controller.connectionDiagnosticsStatus,style:const TextStyle(fontWeight:FontWeight.w600)),
      const Text('Local session stages only. No device names, IPs, pairing codes, file names or secrets. Nothing is sent automatically.',style:TextStyle(color:Colors.white60,fontSize:12)),
      const SizedBox(height:8),OutlinedButton.icon(onPressed:()async{await Clipboard.setData(ClipboardData(text:controller.copyableConnectionDiagnostics()));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Connection diagnostics copied')));},icon:const Icon(Icons.copy),label:const Text('Copy connection diagnostics')),
    ])),
    panel(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('REMEMBERED DEVICE',style:TextStyle(color:teal)),
      const SizedBox(height:8),
      Text(controller.rememberedPeerName??'No remembered device'),
      if(controller.rememberedPeerName!=null)Text(controller.rememberedAutoReceive?'Future auto-receive allowed':'Future incoming files require approval.',style:const TextStyle(color:Colors.white60)),
      if(controller.rememberStatus.isNotEmpty)Padding(padding:const EdgeInsets.only(top:6),child:Text(controller.rememberStatus,style:const TextStyle(color:Colors.white60,fontSize:12))),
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
/// Only the cassette paint surface ticks. Layout and peer controls never
/// rebuild on the animation frame. Reduced-motion preference stops the ticker.
class CassetteDeck extends StatefulWidget{
  final bool active;final int? percent;
  const CassetteDeck({super.key,required this.active,this.percent});
  @override State<CassetteDeck> createState()=>_CassetteDeckState();
}
class _CassetteDeckState extends State<CassetteDeck> with SingleTickerProviderStateMixin{
  late final AnimationController _turns=AnimationController(vsync:this,duration:const Duration(milliseconds:2700));
  bool _reduceMotion=false;
  void _sync(){
    if(widget.active&&!_reduceMotion){if(!_turns.isAnimating)_turns.repeat();}
    else if(_turns.isAnimating)_turns.stop();
  }
  @override void didChangeDependencies(){super.didChangeDependencies();_reduceMotion=MediaQuery.disableAnimationsOf(context);_sync();}
  @override void didUpdateWidget(covariant CassetteDeck oldWidget){super.didUpdateWidget(oldWidget);_sync();}
  @override Widget build(BuildContext context)=>Semantics(label:widget.percent==null?'Cassette illustration':'File transfer progress',value:widget.percent==null?null:'${widget.percent}%',child:RepaintBoundary(child:CustomPaint(painter:CassettePainter(active:widget.active,turns:_turns,percent:widget.percent))));
  @override void dispose(){_turns.dispose();super.dispose();}
}
class CassettePainter extends CustomPainter{
  final bool active;final Animation<double> turns;final int? percent;
  CassettePainter({required this.active,required this.turns,this.percent}):super(repaint:turns);
  @override void paint(Canvas c,Size s){
    final p=Paint()..color=const Color(0xff234258);final r=RRect.fromRectAndRadius(Rect.fromLTWH(10,12,s.width-20,s.height-24),const Radius.circular(17));c.drawRRect(r,p);
    p.color=percent==null?teal:const Color(0xff476b81);p.style=PaintingStyle.stroke;p.strokeWidth=2;c.drawRRect(r,p);
    if(percent!=null&&percent!>0){final outline=Path()..addRRect(r);final metric=outline.computeMetrics().first;p.color=teal;p.strokeCap=StrokeCap.round;c.drawPath(metric.extractPath(0,metric.length*(percent!.clamp(0,100)/100)),p);}
    p.style=PaintingStyle.fill;
    p.color=const Color(0xff0b1c2a);c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(35,35,s.width-70,53),const Radius.circular(7)),p);
    final y=61.5;for(final x in [s.width*.32,s.width*.68]){
      p.color=teal;c.drawCircle(Offset(x,y),18,p);p.color=dark;c.drawCircle(Offset(x,y),9,p);p.color=surface;c.drawCircle(Offset(x,y),4,p);
      c.save();c.translate(x,y);c.rotate((x<s.width/2?1:-1)*turns.value*math.pi*2);
      p.color=dark;p.strokeWidth=2;p.strokeCap=StrokeCap.round;
      for(var k=0;k<6;k++){final a=k*math.pi/3;p.strokeWidth=k==0?3:2;c.drawLine(Offset(math.cos(a)*(k==0?9:10),math.sin(a)*(k==0?9:10)),Offset(math.cos(a)*16,math.sin(a)*16),p);}c.restore();
    }
    p.color=active||percent==100?teal:const Color(0xff476b81);c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(65,94,s.width-130,13),const Radius.circular(3)),p);
    if(percent!=null){final text=TextPainter(text:TextSpan(text:'$percent%',style:TextStyle(color:active||percent==100?dark:Colors.white,fontWeight:FontWeight.w800,fontSize:11)),textDirection:TextDirection.ltr)..layout();text.paint(c,Offset((s.width-text.width)/2,94+(13-text.height)/2));text.dispose();}
  }
  @override bool shouldRepaint(CassettePainter old)=>old.active!=active||old.turns!=turns||old.percent!=percent;
}

