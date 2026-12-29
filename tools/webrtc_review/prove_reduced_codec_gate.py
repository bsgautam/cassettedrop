#!/usr/bin/env python3
"""Review-only proof for exactly three pinned nominal H264 labels.
Never compiles. Fail closed on every other codec-labelled source/dep/config,
missing target/command evidence, changed source, or enabled codec macro.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

PIN = '45da21b2e48019b9b7c4ef158e73aad7cfb7793e'
TARGET = '//libwebrtc:libwebrtc'
EXPECTED_HASHES = {
  "api/video_codecs/BUILD.gn": {
    "size": 12353,
    "sha256": "21a3df0a647dddc50d84893569d4a4661c97332fb12644a4cd243b01639d84cf",
    "gitBlobSha1": "07d343db5d2412b17b4e9bff46aa3ac7dbfdc052"
  },
  "modules/video_coding/BUILD.gn": {
    "size": 40310,
    "sha256": "730a78f64cb2351c3d9b537fd0d8061833e907b893810f5cd93c5abfd7522910",
    "gitBlobSha1": "3b09a356946e88254acd443e755d7f91ef0cdb52"
  },
  "api/video_codecs/video_encoder_factory_template_open_h264_adapter.h": {
    "size": 1855,
    "sha256": "db19bad4b3c7e026a7fc3acb01e157ad3cf4bc4af47f30b826816b5c719c7ced",
    "gitBlobSha1": "837ef6ef98c5ce523bf5c0a56d1e2c4fade4b5dd"
  },
  "modules/video_coding/h264_sprop_parameter_sets.cc": {
    "size": 1783,
    "sha256": "1a81200facdc40a8a17a8378795e2d4792f71c2383d3a7ff301a71e56bfc5bc5",
    "gitBlobSha1": "9c8e382fdb49c9977cbde82d5f0fe32a065ef911"
  },
  "modules/video_coding/h264_sprop_parameter_sets.h": {
    "size": 1142,
    "sha256": "ec9123dbf33b925ca2ca9b0cefb05569bdebd7d97c89e9c6bcc7eba5f7cedb3d",
    "gitBlobSha1": "8a32f31cc0e4c0908c2e30967a52bbd0b67cdd42"
  },
  "modules/video_coding/codecs/h264/h264.cc": {
    "size": 6318,
    "sha256": "c2f2f5ecd4a0f92d76c2e28c37cea54412c6e4a0c50fbe3c61892ffaa4d98175",
    "gitBlobSha1": "919a80ce85306ecbcec509e0b04da4e04ccc6077"
  },
  "modules/video_coding/codecs/h264/h264_color_space.cc": {
    "size": 5404,
    "sha256": "ba20d85676a96a50f2438bbda69bc02e4231d3b7f1e5a4bfe70905cb1766057d",
    "gitBlobSha1": "e5c103746af99ad0f272cf18ff3787699357a76f"
  },
  "modules/video_coding/codecs/h264/h264_color_space.h": {
    "size": 1195,
    "sha256": "04938b213588a8899bb396c0c34f08a0e617dced4be254fd0a6e95cfc433b973",
    "gitBlobSha1": "5a9357518482f1c7fca87e64f09e8401403b462c"
  },
  "modules/video_coding/codecs/h264/h264_decoder_impl.cc": {
    "size": 26775,
    "sha256": "cf40246eeb297a0f8f083120e9e2ded19ad05810a8613872b2967d93b82247f0",
    "gitBlobSha1": "e40ce0ac1f4cfec94268f986907af2e9e5c1532d"
  },
  "modules/video_coding/codecs/h264/h264_decoder_impl.h": {
    "size": 3913,
    "sha256": "5816051c1d9d096cde6e1338db023ae514e06bec580ed32de4e72acf04a7708c",
    "gitBlobSha1": "626d9e09f7c3a9512dfa216c4e39ec1278d44926"
  },
  "modules/video_coding/codecs/h264/h264_encoder_impl.cc": {
    "size": 32291,
    "sha256": "5881e961edbdb474026a5fd35bd7633774a62f6402a16f3ca6ea8f1b1aa47a30",
    "gitBlobSha1": "b682013e626d481cac3b73f0657f718d23a8dcc8"
  },
  "modules/video_coding/codecs/h264/h264_encoder_impl.h": {
    "size": 4585,
    "sha256": "2bdcc58e352e611d5eff196fcada153a0d019c22d935ec9f31e18f26544c030f",
    "gitBlobSha1": "efe0679fb07014243fa5ff63f7f9464bab9280d1"
  },
  "modules/video_coding/codecs/h264/include/h264.h": {
    "size": 2957,
    "sha256": "78ffe424e171e31a52429fa6a9f4306161beb54e503ee2c9da7328a38baab6c5",
    "gitBlobSha1": "6255ce95cb1f34505cfa4b60bd5ce4106d1821dd"
  }
}
ALLOWED = {
    '//api/video_codecs:video_encoder_factory_template_open_h264_adapter': {
        '//api/video_codecs/video_encoder_factory_template_open_h264_adapter.h',
    },
    '//modules/video_coding:h264_sprop_parameter_sets': {
        '//modules/video_coding/h264_sprop_parameter_sets.cc',
        '//modules/video_coding/h264_sprop_parameter_sets.h',
    },
    '//modules/video_coding:webrtc_h264': {
        '//modules/video_coding/codecs/h264/'+p for p in (
            'h264.cc','h264_color_space.cc','h264_color_space.h',
            'h264_decoder_impl.cc','h264_decoder_impl.h','h264_encoder_impl.cc',
            'h264_encoder_impl.h','include/h264.h',
        )
    },
}
FORBIDDEN = re.compile(r'ffmpeg|openh264|h[._-]?26[45x]|hevc|libavcodec|libavformat|libavutil',re.I)
CODEC_MACRO = re.compile(r'(?:WEBRTC|RTC)_(?:USE|ENABLE)_H26[45]',re.I)
EDGE_FIELDS = ('deps','public_deps','data_deps')
SOURCE_FIELDS = ('sources','inputs','public')
FLAG_FIELDS = ('defines','cflags','cflags_c','cflags_cc','cflags_objc','cflags_objcc',
               'asmflags','ldflags','libs','lib_dirs','configs','public_configs',
               'all_dependent_configs','include_dirs','script','args')
SUMMARY_FIELDS = ('type',)+EDGE_FIELDS+SOURCE_FIELDS+FLAG_FIELDS
COMPILED = {'.c','.cc','.cpp','.cxx','.m','.mm'}

def dump(path, value):
    path.write_text(json.dumps(value,indent=2,sort_keys=True),encoding='utf-8')
def sha(data):
    return hashlib.sha256(data).hexdigest()
def checked_json(raw):
    value=json.loads(raw)
    if not isinstance(value,dict) or not value:
        raise RuntimeError('Expected nonempty GN target map')
    return value
def string_values(value):
    if isinstance(value,str):
        yield value
    elif isinstance(value,list):
        for entry in value:
            yield from string_values(entry)
    elif isinstance(value,dict):
        for entry in value.values():
            yield from string_values(entry)
def path_key(path):
    return os.path.normcase(os.path.realpath(str(path)))
def git_bytes(src,*args):
    return subprocess.check_output(['git',*args],cwd=src,timeout=30)
def verify_sources(src):
    if git_bytes(src,'rev-parse','HEAD').decode().strip()!=PIN:
        raise RuntimeError('WebRTC pinned revision changed')
    result={}
    for rel,expected in EXPECTED_HASHES.items():
        blob=git_bytes(src,'rev-parse',PIN+':'+rel).decode().strip()
        pinned=git_bytes(src,'cat-file','blob',PIN+':'+rel)
        if blob!=expected['gitBlobSha1'] or sha(pinned)!=expected['sha256'] or len(pinned)!=expected['size']:
            raise RuntimeError('Pinned reviewed source object mismatched: '+rel)
        f=src/rel
        if not f.is_file() or not f.resolve().is_relative_to(src.resolve()):
            raise RuntimeError('Reviewed source missing or outside tree: '+rel)
        working=f.read_bytes()
        # Exact Git object is checked first; allow only Windows CRLF checkout
        # conversion, not source edits or arbitrary whitespace normalization.
        if working!=pinned and working.replace(b'\r\n',b'\n')!=pinned:
            raise RuntimeError('Reviewed working source changed: '+rel)
        result[rel]={**expected,'workingSha256':sha(working),'workingMatchesPinnedAfterCRLF':True}
    return result

def verify_graph(closure, summaries, defines_by_target):
    blocked=[]
    proof={}
    for label in sorted(closure):
        summary=summaries.get(label)
        if not isinstance(summary,dict):
            blocked.append('missing GN target summary: '+label);continue
        if FORBIDDEN.search(label) and label not in ALLOWED:
            blocked.append('unreviewed codec target: '+label)
        declared_defines=defines_by_target.get(label)
        if isinstance(declared_defines,dict): declared_defines=declared_defines.get('defines',[])
        if not isinstance(declared_defines,list):
            blocked.append('missing effective defines: '+label)
        else:
            for define in string_values(declared_defines):
                if FORBIDDEN.search(define) or CODEC_MACRO.search(define):
                    blocked.append(label+' effective define: '+define)
        for field in EDGE_FIELDS:
            for dep in string_values(summary.get(field,[])):
                if dep not in closure:
                    blocked.append(label+' dependency absent from proven closure: '+dep)
                if FORBIDDEN.search(dep) and dep not in ALLOWED:
                    blocked.append(label+' unreviewed codec dependency: '+dep)
        for field in SOURCE_FIELDS:
            for path in string_values(summary.get(field,[])):
                if FORBIDDEN.search(path) and path not in ALLOWED.get(label,set()):
                    blocked.append(label+' unreviewed codec '+field+': '+path)
        for field in FLAG_FIELDS:
            for value in string_values(summary.get(field,[])):
                if FORBIDDEN.search(value) or CODEC_MACRO.search(value):
                    blocked.append(label+' codec-related '+field+': '+value)
        if label in ALLOWED:
            sources=set(string_values(summary.get('sources',[])))
            if sources != ALLOWED[label]:
                blocked.append(label+' exact reviewed source set differs')
            proof[label]={k:summary[k] for k in SUMMARY_FIELDS if k in summary}
            proof[label]['effectiveDefines']=declared_defines
    for label in ALLOWED:
        if label not in closure:
            blocked.append('expected reviewed nominal label absent: '+label)
    return sorted(set(blocked)),proof

def verify_commands(src,closure,summaries,commands):
    blocked=[];file_commands={};count=0
    if not isinstance(commands,list) or not commands: raise RuntimeError('No actual compile command database')
    for entry in commands:
        if not isinstance(entry,dict) or not isinstance(entry.get('file'),str) or not isinstance(entry.get('directory'),str):
            raise RuntimeError('Malformed actual compile command')
        command=entry.get('command')
        if not isinstance(command,str):
            args=entry.get('arguments')
            if not isinstance(args,list) or not all(isinstance(x,str) for x in args):
                raise RuntimeError('Missing actual command flags')
            command=' '.join(args)
        # Check all exported commands (including unrelated targets): #ifdef
        # treats even =0 as defined. Never accept a codec enabling macro.
        if CODEC_MACRO.search(command):
            blocked.append('forbidden codec macro in actual command: '+entry['file'])
        if re.search(r'(?:^|\s)"?@',command):
            blocked.append('unexpanded compiler response file: '+entry['file'])
        key=path_key(Path(entry['directory'])/entry['file'])
        file_commands.setdefault(key,[]).append(sha(command.encode('utf-8')))
        count+=1
    exact_reviewed={};source_count=0
    for label in sorted(closure):
        for path in string_values(summaries.get(label,{}).get('sources',[])):
            if Path(path).suffix.lower() not in COMPILED:continue
            if not path.startswith('//'):
                blocked.append('unexpected compiler source path: '+label+' '+path);continue
            key=path_key(src/path[2:])
            source_count+=1
            hashes=file_commands.get(key)
            if not hashes:
                blocked.append('missing actual compile command: '+label+' '+path)
            if label in ALLOWED and path in ALLOWED[label]:
                exact_reviewed[path]=sorted(set(hashes or []))
    return sorted(set(blocked)),{'totalExportedCommands':count,'closureCompiledSourceReferences':source_count,
                                 'reviewedSourceCommandSha256':exact_reviewed}

def main():
    p=argparse.ArgumentParser()
    p.add_argument('--source',required=True,type=Path)
    p.add_argument('--out',required=True,type=Path)
    p.add_argument('--report',required=True,type=Path)
    p.add_argument('--gnpy',required=True,type=Path)
    a=p.parse_args();src=a.source.resolve();out=a.out.resolve();report=a.report.resolve()
    blocked=[];proof={'target':TARGET,'pinnedWebrtc':PIN,'passed':False,'reviewedNominalLabels':sorted(ALLOWED)}
    original_gate=json.loads((report/'codec-gate.json').read_text(encoding='utf-8'))
    proof['previousConservativeEvidence']=original_gate.get('evidence',[])
    try:
        proof['pinnedSources']=verify_sources(src)
        proof['reviewedGuardFindings']={
            'adapter':'No formats, null encoder and false support when WEBRTC_USE_H264 absent.',
            'h264':'Codec support false and factory implementation guarded; format metadata/stubs remain.',
            'encoder_decoder_color_space':'Implementation translation units entirely inside WEBRTC_USE_H264 guards.',
            'sprop':'Base64 decode of SDP parameter-set metadata, not video decoding.',
        }
        def desc(label,field=None):
            cmd=[sys.executable,str(a.gnpy),'desc','--format=json',str(out),label]
            if field:cmd.append(field)
            print('GN evidence query:',label,field or 'summary',flush=True)
            return checked_json(subprocess.check_output(cmd,cwd=src,timeout=180,encoding='utf-8'))
        deps=(report/'gn-transitive-deps.txt').read_text(encoding='utf-8')
        dep_lines=[line.strip() for line in deps.splitlines() if line.strip()]
        if not dep_lines or any(not line.startswith('//') or ' ' in line for line in dep_lines):
            raise RuntimeError('Unrecognized GN transitive dependency label output')
        closure=set(dep_lines)|{TARGET}
        summaries=desc('//*')
        effective=desc('//*','defines')
        subset={k:{f:v for f,v in summaries[k].items() if f in SUMMARY_FIELDS} for k in closure if k in summaries}
        dump(report/'gn-closure-evidence.json',subset)
        proof['closureTargets']=len(closure)
        proof['closureSummaries']=len(subset)
        proof['closureEffectiveDefines']=sum(1 for k in closure if k in effective)
        v,nominal=verify_graph(closure,summaries,effective);blocked.extend(v)
        # Explicit per-label queries from GN, not inferred root metadata.
        for label in sorted(ALLOWED):
            one=desc(label)
            one_d=desc(label,'defines')
            actual=one.get(label)
            if not isinstance(actual,dict) or set(string_values(actual.get('sources',[])))!=ALLOWED[label]:
                blocked.append('explicit GN reviewed source set mismatch: '+label)
            if actual!=summaries.get(label) or one_d.get(label)!=effective.get(label):
                blocked.append('explicit GN target/define query disagrees with full graph: '+label)
        proof['nominalTargetDetails']=nominal
        commands_path=out/'compile_commands.json'
        raw=commands_path.read_bytes()
        proof['compileCommandsSha256']=sha(raw)
        commands=json.loads(raw)
        v,counts=verify_commands(src,closure,summaries,commands);blocked.extend(v);proof['commandEvidence']=counts
        # An upstream notice is not patent clearance, but presence of these
        # third-party codec names is independent evidence to stop.
        notice=(report/'LICENSE.md').read_text(encoding='utf-8')
        if re.search(r'ffmpeg|openh264|hevc',notice,re.I):
            blocked.append('unexpected codec name in exact target notice')
    except Exception as exc:
        blocked.append('proof unavailable: '+type(exc).__name__+': '+str(exc)[:400])
    proof['blocked']=sorted(set(blocked))
    proof['passed']=not blocked
    dump(report/'enhanced-codec-proof.json',proof)
    dump(report/'codec-gate.json',{'target':TARGET,'passed':not blocked,'evidence':proof['blocked'],
                                 'reviewedNominalLabels':sorted(ALLOWED),
                                 'enhancedProof':'enhanced-codec-proof.json'})
    print('Enhanced exact-source/full-closure codec gate:', 'PASS' if not blocked else 'BLOCKED',
          len(proof['blocked']),'unresolved evidence items',flush=True)
    if blocked:
        for item in proof['blocked'][:30]: print('BLOCK:',item,flush=True)
        sys.exit(1)

if __name__=='__main__': main()
