import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const cassetteDefaultAccent=Color(0xff9cefe4);
const cassetteAccentPresets=<Color>[
  cassetteDefaultAccent,Color(0xff64b5f6),Color(0xffb39ddb),
  Color(0xfff7b267),Color(0xfff48fb1),Color(0xffa5d66d),
];

Color? parseAccent(String value){
  final text=value.trim();
  if(!RegExp(r'^#?[0-9a-fA-F]{6}$').hasMatch(text))return null;
  return Color(0xff000000|int.parse(text.replaceFirst('#',''),radix:16));
}
String accentHex(Color color)=>'#'+(color.toARGB32()&0xffffff).toRadixString(16).padLeft(6,'0').toUpperCase();

double contrastRatio(Color a,Color b){
  final x=a.computeLuminance(),y=b.computeLuminance();
  return ((x>y?x:y)+.05)/((x>y?y:x)+.05);
}
Color readableAccent(Color selected,List<Color> backgrounds,{double minimum=4.5}){
  bool good(Color c)=>backgrounds.every((b)=>contrastRatio(c,b)>=minimum);
  if(good(selected))return selected;
  final toward=backgrounds.first.computeLuminance()<.35?Colors.white:Colors.black;
  for(var step=1;step<=100;step++){
    final c=Color.lerp(selected,toward,step/100)!;
    if(good(c))return c;
  }
  return toward;
}
Color contrastingInk(Color color)=>contrastRatio(Colors.black,color)>=contrastRatio(Colors.white,color)?Colors.black:Colors.white;

@immutable
class AppearanceSettings {
  final ThemeMode mode;
  final Color accent;
  final bool miniModeEnabled;
  const AppearanceSettings({this.mode=ThemeMode.dark,this.accent=cassetteDefaultAccent,this.miniModeEnabled=false});
  AppearanceSettings copyWith({ThemeMode? mode,Color? accent,bool? miniModeEnabled})=>AppearanceSettings(mode:mode??this.mode,accent:accent??this.accent,miniModeEnabled:miniModeEnabled??this.miniModeEnabled);
  Map<String,Object> toJson()=>{'theme':mode.name,'accent':accentHex(accent),'miniModeEnabled':miniModeEnabled};
  factory AppearanceSettings.fromJson(Object? raw){
    if(raw is! Map)return const AppearanceSettings();
    final mode=switch(raw['theme']){'light'=>ThemeMode.light,'system'=>ThemeMode.system,_=>ThemeMode.dark};
    final value=raw['accent'];
    return AppearanceSettings(mode:mode,accent:value is String?parseAccent(value)??cassetteDefaultAccent:cassetteDefaultAccent,miniModeEnabled:raw['miniModeEnabled']==true);
  }
}
class AppearanceController extends ChangeNotifier {
  AppearanceController({Future<File> Function()? fileProvider}):_fileProvider=fileProvider??_file;
  final Future<File> Function() _fileProvider;
  AppearanceSettings settings=const AppearanceSettings();
  String? persistenceError;
  Future<void> _writes=Future.value();
  bool _disposed=false,_edited=false;
  static Future<File> _file() async {
    final dir=await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}appearance-v1.json');
  }
  Future<void> load()async{
    try{
      final file=await _fileProvider();
      if(!await file.exists())return;
      if(await file.length()>4096)throw const FormatException('Appearance preferences too large');
      final loaded=AppearanceSettings.fromJson(jsonDecode(await file.readAsString()));
      if(!_disposed&&!_edited){settings=loaded;notifyListeners();}
    }catch(_){if(!_disposed&&!_edited){persistenceError='Saved appearance could not be loaded.';notifyListeners();}}
  }
  Future<void> set(AppearanceSettings next){
    if(_disposed)return Future.value();
    _edited=true;settings=next;persistenceError=null;notifyListeners();
    _writes=_writes.then((_)async{
      File? temp;
      try{
        final file=await _fileProvider();
        await file.parent.create(recursive:true);
        temp=File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode(next.toJson()),flush:true);
        await temp.rename(file.path);
        if(!_disposed&&identical(settings,next)){persistenceError=null;notifyListeners();}
      }catch(_){
        if(!_disposed&&identical(settings,next)){persistenceError='Appearance changed for now; saving preferences failed.';notifyListeners();}
      }finally{try{if(temp!=null&&await temp.exists())await temp.delete();}catch(_){}}
    });
    return _writes;
  }
  @override void dispose(){_disposed=true;super.dispose();}
}
class AppearanceScope extends InheritedNotifier<AppearanceController>{
  const AppearanceScope({super.key,required AppearanceController controller,required super.child}):super(notifier:controller);
  static AppearanceController? maybeOf(BuildContext context)=>context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}
@immutable
class CassettePalette extends ThemeExtension<CassettePalette>{
  final Color background,surface,border,nav,muted,accent,accentInk,success,warning,connectedChip,disconnectedChip,tapeBody,tapeWindow,tapeTrack,tapeInk;
  const CassettePalette({required this.background,required this.surface,required this.border,required this.nav,required this.muted,required this.accent,required this.accentInk,required this.success,required this.warning,required this.connectedChip,required this.disconnectedChip,required this.tapeBody,required this.tapeWindow,required this.tapeTrack,required this.tapeInk});
  factory CassettePalette.forTheme(Brightness brightness,Color chosen){
    final dark=brightness==Brightness.dark;
    // Keep the exact original palette when reset. Custom colors generate a
    // coherent tonal family rather than replacing only accent-colored text.
    if(chosen!=cassetteDefaultAccent){
      final selected=HSLColor.fromColor(chosen);
      // Preserve hue and saturation, but cap saturation to keep large surfaces
      // calm. Neutral colors intentionally produce neutral themes.
      Color tone(double lightness,double saturationScale) =>
        selected.withSaturation((selected.saturation*saturationScale).clamp(0.0,1.0).toDouble()).withLightness(lightness).toColor();
      final bg=tone(dark ? 0.105 : 0.945,.46);
      final panel=tone(dark ? 0.165 : 0.985,.43);
      final nav=tone(dark ? 0.135 : 0.900,.50);
      final tape=tone(dark ? 0.245 : 0.875,.52);
      final track=tone(dark ? 0.205 : 0.925,.40);
      final disconnected=tone(dark ? 0.195 : 0.910,.46);
      final backgrounds=[bg,panel,nav,tape,track,disconnected];
      final accent=readableAccent(chosen,backgrounds);
      final muted=readableAccent(tone(dark ? 0.72 : 0.28,.22),backgrounds);
      final ink=readableAccent(tone(dark ? 0.94 : 0.13,.18),backgrounds);
      return CassettePalette(background:bg,surface:panel,nav:nav,
        border:readableAccent(tone(dark ? 0.43 : 0.56,.52),[bg,panel,nav],minimum:3),
        muted:muted,accent:accent,accentInk:contrastingInk(accent),
        success:dark?const Color(0xffa6f4c5):const Color(0xff146b59),
        warning:readableAccent(dark?const Color(0xffffb76b):const Color(0xff995000),backgrounds),
        connectedChip:dark?const Color(0xff164039):const Color(0xffd4eee4),
        disconnectedChip:disconnected,tapeBody:tape,
        tapeWindow:tone(dark ? 0.08 : 0.82,.55),tapeTrack:track,tapeInk:ink);
    }
    final bg=dark?const Color(0xff0a1524):const Color(0xfff3f7fa);
    final panel=dark?const Color(0xff122539):Colors.white;
    final tape=dark?const Color(0xff234258):const Color(0xffdbe8ed);
    final accent=readableAccent(chosen,[bg,panel,tape]);
    return CassettePalette(background:bg,surface:panel,
      border:dark?const Color(0xff29475e):const Color(0xffb9c9d3),
      nav:dark?const Color(0xff101e2f):const Color(0xffe4edf3),
      muted:dark?Colors.white60:const Color(0xff465865),
      accent:accent,accentInk:dark&&chosen==cassetteDefaultAccent?bg:contrastingInk(accent),
      success:dark?cassetteDefaultAccent:const Color(0xff146b59),
      warning:dark?Colors.orangeAccent:const Color(0xff995000),
      connectedChip:dark?const Color(0xff164039):const Color(0xffd4eee4),
      disconnectedChip:dark?const Color(0xff1b344b):const Color(0xffdce8ef),
      tapeBody:tape,tapeWindow:dark?const Color(0xff0b1c2a):const Color(0xffbfd4dd),
      tapeTrack:dark?const Color(0xff476b81):const Color(0xffc8d9e3),
      tapeInk:dark?Colors.white:const Color(0xff223744));
  }
  static CassettePalette of(BuildContext c)=>Theme.of(c).extension<CassettePalette>()??CassettePalette.forTheme(Brightness.dark,cassetteDefaultAccent);
  @override CassettePalette copyWith()=>this;
  @override CassettePalette lerp(covariant CassettePalette? other,double t){
    if(other==null)return this;
    if(t==0)return this;
    if(t==1)return other;
    // Avoid a muddy mid-point when swapping dark and light mode; animate
    // hue changes within a brightness family.
    if((background.computeLuminance()<.35)!=(other.background.computeLuminance()<.35))return t<.5?this:other;
    Color mix(Color a,Color b)=>Color.lerp(a,b,t)!;
    return CassettePalette(background:mix(background,other.background),surface:mix(surface,other.surface),
      border:mix(border,other.border),nav:mix(nav,other.nav),muted:mix(muted,other.muted),
      accent:mix(accent,other.accent),accentInk:mix(accentInk,other.accentInk),
      success:mix(success,other.success),warning:mix(warning,other.warning),
      connectedChip:mix(connectedChip,other.connectedChip),disconnectedChip:mix(disconnectedChip,other.disconnectedChip),
      tapeBody:mix(tapeBody,other.tapeBody),tapeWindow:mix(tapeWindow,other.tapeWindow),
      tapeTrack:mix(tapeTrack,other.tapeTrack),tapeInk:mix(tapeInk,other.tapeInk));
  }
}
ThemeData cassetteTheme(Brightness brightness,Color selected){
  final p=CassettePalette.forTheme(brightness,selected);
  final scheme=ColorScheme.fromSeed(seedColor:selected,brightness:brightness,surface:p.surface);
  // Preserve the original dark Material seed, while custom/light palettes
  // receive readable primary ink for filled actions and progress.
  if(selected==cassetteDefaultAccent){
    final resolved=brightness==Brightness.dark?scheme:scheme.copyWith(primary:p.accent,onPrimary:p.accentInk);
    return ThemeData(useMaterial3:true,brightness:brightness,colorScheme:resolved,scaffoldBackgroundColor:p.background,extensions:[p],inputDecorationTheme:const InputDecorationTheme(border:OutlineInputBorder()));
  }
  final dark=brightness==Brightness.dark;
  final fg=readableAccent(dark?Colors.white:const Color(0xff17202a),[p.background,p.surface,p.nav,p.disconnectedChip,p.tapeBody,p.tapeTrack]);
  final error=readableAccent(dark?const Color(0xffffb4ab):const Color(0xffa32324),[p.background,p.surface,p.nav]);
  final resolved=scheme.copyWith(
    primary:p.accent,onPrimary:p.accentInk,primaryContainer:p.accent,onPrimaryContainer:p.accentInk,
    secondary:p.accent,onSecondary:p.accentInk,secondaryContainer:p.accent,onSecondaryContainer:p.accentInk,
    tertiary:p.accent,onTertiary:p.accentInk,tertiaryContainer:p.disconnectedChip,onTertiaryContainer:fg,
    surface:p.surface,onSurface:fg,onSurfaceVariant:p.muted,
    surfaceContainerLowest:p.background,surfaceContainerLow:p.nav,surfaceContainer:p.surface,
    surfaceContainerHigh:p.disconnectedChip,surfaceContainerHighest:p.tapeBody,
    outline:p.border,outlineVariant:p.border,error:error,onError:contrastingInk(error),
  );
  return ThemeData(useMaterial3:true,brightness:brightness,colorScheme:resolved,scaffoldBackgroundColor:p.background,
    extensions:[p],appBarTheme:AppBarTheme(backgroundColor:p.nav,foregroundColor:fg),
    navigationBarTheme:NavigationBarThemeData(backgroundColor:p.nav,indicatorColor:p.accent),
    dividerTheme:DividerThemeData(color:p.border),
    progressIndicatorTheme:ProgressIndicatorThemeData(color:p.accent,linearTrackColor:p.tapeTrack),
    inputDecorationTheme:InputDecorationTheme(
      filled:true,fillColor:p.disconnectedChip,
      border:OutlineInputBorder(borderSide:BorderSide(color:p.border)),
      enabledBorder:OutlineInputBorder(borderSide:BorderSide(color:p.border)),
      focusedBorder:OutlineInputBorder(borderSide:BorderSide(color:p.accent,width:2)),
    ));
}

class AppearancePanel extends StatelessWidget{
  const AppearancePanel({super.key});
  Future<void> _custom(BuildContext context,AppearanceController model) async {
    final initial=model.settings.accent;
    Color? parsed=initial;
    final selected=await showDialog<Color>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:const Text('Custom theme color'),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        TextFormField(initialValue:accentHex(initial),autocorrect:false,inputFormatters:[LengthLimitingTextInputFormatter(7)],decoration:InputDecoration(labelText:'Hex color (#RRGGBB)',errorText:parsed==null?'Enter six hexadecimal digits':null),onChanged:(v)=>update(()=>parsed=parseAccent(v))),
        const SizedBox(height:12),
        if(parsed!=null)Container(width:double.infinity,padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:parsed,borderRadius:BorderRadius.circular(12)),child:Text('Theme preview',style:TextStyle(color:contrastingInk(parsed!),fontWeight:FontWeight.bold))),
        const SizedBox(height:8),const Text('Backgrounds, panels and controls use coordinated shades of this color. Text and buttons may be adjusted for readable contrast.'),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:parsed==null?null:()=>Navigator.pop(ctx,parsed),child:const Text('Apply'))],
    )));
    if(selected!=null)await model.set(model.settings.copyWith(accent:selected));
  }
  @override Widget build(BuildContext context){
    final model=AppearanceScope.maybeOf(context);
    if(model==null)return const SizedBox.shrink();
    final p=CassettePalette.of(context),value=model.settings;
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('APPEARANCE',style:TextStyle(color:p.accent)),
      const SizedBox(height:8),
      Wrap(spacing:8,runSpacing:6,children:[for(final item in [ThemeMode.light,ThemeMode.dark,ThemeMode.system])ChoiceChip(label:Text(switch(item){ThemeMode.system=>'System',ThemeMode.light=>'Light',ThemeMode.dark=>'Dark'}),selected:item==value.mode,onSelected:(_)=>unawaited(model.set(value.copyWith(mode:item))))]),
      const SizedBox(height:12),const Text('Theme color',style:TextStyle(fontWeight:FontWeight.w600)),
      const SizedBox(height:6),
      Wrap(spacing:8,runSpacing:8,children:[for(final color in cassetteAccentPresets)Semantics(label:'Accent ${accentHex(color)}',selected:color==value.accent,button:true,child:Tooltip(message:accentHex(color),child:InkWell(borderRadius:BorderRadius.circular(24),onTap:()=>unawaited(model.set(value.copyWith(accent:color))),child:Container(width:44,height:44,decoration:BoxDecoration(color:color,shape:BoxShape.circle,border:Border.all(color:p.border,width:2)),child:color==value.accent?Icon(Icons.check,color:contrastingInk(color)):null))))]),
      const SizedBox(height:6),
      Wrap(spacing:6,runSpacing:4,children:[OutlinedButton(onPressed:()=>_custom(context,model),child:const Text('Custom theme color')),TextButton(onPressed:()=>unawaited(model.set(value.copyWith(accent:cassetteDefaultAccent))),child:const Text('Reset theme color'))]),
      Text('Selected: ${accentHex(value.accent)}',style:TextStyle(color:p.muted,fontSize:12)),
      if(model.persistenceError!=null)Text(model.persistenceError!,style:TextStyle(color:p.warning,fontSize:12)),
    ]);
  }
}
