#!/usr/bin/env python3
"""Review-only patch for the exact upstream WebRTC build.py.
No source build is run by this preparer. The generated gate halts before Ninja
on incomplete provenance, license generator failure, or any codec target evidence.
"""
from pathlib import Path
import subprocess
import sys
import ast

BUILD = "deee3315bb4973125f23026e0e78ce26541f988c"
WRAPPER = "584149477d9c9232fc4ea47229d88a69e8201d10"
WEBRTC = "45da21b2e48019b9b7c4ef158e73aad7cfb7793e"
DEPOT = "e3c9f56cb18a39d0986507614bcd38d33d5aaeba"
def checked_head(path,expected):
    actual=subprocess.check_output(["git","rev-parse","HEAD"],cwd=path,text=True).strip()
    if actual!=expected: raise SystemExit("Pinned upstream checkout mismatch")
def replace_once(s,old,new):
    if s.count(old)!=1: raise SystemExit("Pinned upstream context mismatch")
    return s.replace(old,new,1)
def main():
    root=Path(sys.argv[1]).resolve()
    mode=sys.argv[2] if len(sys.argv)==3 else 'reduced'
    if mode not in {'original','reduced'}: raise SystemExit('Review mode must be original or reduced')
    checked_head(root,BUILD)
    checked_head(root/"libwebrtc",WRAPPER)
    original=root/"scripts/build.py"
    content=original.read_text(encoding="utf-8")
    start=content.index("def build_libwebrtc(")
    end=content.index("\n# ---------------------------------------------------------------------------\n# Unit tests",start)
    section=content[start:end]
    for old,new in ([
        ("'ffmpeg_branding=\"Chrome\"',", "'ffmpeg_branding=\"Chromium\"',\n        'proprietary_codecs=false',"),
        ("'rtc_use_h264=true',","'rtc_use_h264=false',"),
        ("'rtc_use_h265=true',","'rtc_use_h265=false',"),
    ] if mode=='reduced' else []):
        section=replace_once(section,old,new)
    old="    gn_gen(ctx, out, gn_args)\n    ninja(ctx, out, ['libwebrtc', 'libwebrtc_cpp_api_unittests'])"
    new="""    if t.os != 'win' or t.cpu != 'x64' or ctx.debug:
        raise RuntimeError('Review workflow is limited to Windows x64 release')
    run(['gn', 'gen', out, '--fail-on-unused-args', '--args=' + gn_args_str(gn_args)], cwd=ctx.src_dir)
    import json as review_json
    import re as review_re
    import hashlib as review_hashlib
    report = os.path.join(ctx.package_dir, 'review')
    mkdir_p(report)
    expected = {
        'webrtc': '45da21b2e48019b9b7c4ef158e73aad7cfb7793e',
        'wrapper': '584149477d9c9232fc4ea47229d88a69e8201d10',
        'depot_tools': 'e3c9f56cb18a39d0986507614bcd38d33d5aaeba',
    }
    actual = {
        'webrtc': capture(['git','rev-parse','HEAD'], cwd=ctx.src_dir),
        'wrapper': capture(['git','rev-parse','HEAD'], cwd=ctx.libwebrtc_dir),
        'depot_tools': capture(['git','rev-parse','HEAD'], cwd=ctx.depot_tools_dir),
    }
    if actual != expected:
        raise RuntimeError('Source/DEPS tooling pin mismatch')
    with open(os.path.join(report,'source-revisions.json'),'w',encoding='utf-8') as f:
        review_json.dump(actual,f,indent=2)
    shutil.copy2(os.path.join(ctx.src_dir,'DEPS'),os.path.join(report,'DEPS.txt'))
    shutil.copy2(os.path.join(out,'args.gn'),os.path.join(report,'args.gn'))
    with open(os.path.join(report,'gclient-revinfo.txt'),'w',encoding='utf-8') as f:
        f.write(capture(['gclient','revinfo','-a'],cwd=ctx.gclient_dir))
    target='//libwebrtc:libwebrtc'
    gnpy=os.path.join(ctx.depot_tools_dir,'gn.py')
    graph=capture([sys.executable,gnpy,'desc','--all','--format=json',out,target],cwd=ctx.src_dir)
    with open(os.path.join(report,'gn-dependency-graph.json'),'w',encoding='utf-8') as f:
        f.write(graph)
    parsed=review_json.loads(graph)
    if not isinstance(parsed,dict) or not parsed or not any(k.startswith(target) for k in parsed):
        raise RuntimeError('Unexpected GN dependency description')
    deps=capture([sys.executable,gnpy,'desc',out,target,'deps','--all'],cwd=ctx.src_dir)
    with open(os.path.join(report,'gn-transitive-deps.txt'),'w',encoding='utf-8') as f:
        f.write(deps)
    if '//third_party/' not in deps or '//third_party/' not in graph:
        raise RuntimeError('Incomplete GN dependency graph')
    # Deliberately conservative: a nominal disabled H264 target or parser
    # still blocks this run. A later human-reviewed patch must explain it.
    forbidden=review_re.compile(r'ffmpeg|openh264|h[._-]?26[45]|hevc',review_re.I)
    evidence=set(line.strip() for line in deps.splitlines() if forbidden.search(line))
    for label,desc in parsed.items():
        if forbidden.search(label): evidence.add(label)
        if not isinstance(desc,dict): raise RuntimeError('GN target not a mapping')
        for field in ('deps','public_deps','data_deps','sources','inputs','libs'):
            for value in desc.get(field,[]) or []:
                if isinstance(value,str) and forbidden.search(value):
                    evidence.add(label+' '+field+': '+value)
    with open(os.path.join(report,'codec-gate.json'),'w',encoding='utf-8') as f:
        review_json.dump({'target':target,'passed':not evidence,'evidence':sorted(evidence)},f,indent=2)
    # Use the generator in the exact synced and patched WebRTC source checkout.
    # It fails on unmapped third-party dependencies and emits full license text.
    run([sys.executable,os.path.join(ctx.src_dir,'tools_webrtc','libs','generate_licenses.py'),
         '--target',target,report,out],cwd=ctx.src_dir)
    if not os.path.isfile(os.path.join(report,'LICENSE.md')) or os.path.getsize(os.path.join(report,'LICENSE.md')) < 1000:
        raise RuntimeError('Exact target license report not generated')
    shutil.copy2(os.path.join(ctx.libwebrtc_dir,'LICENSE'),os.path.join(report,'WRAPPER-LICENSE.txt'))
    shutil.copy2(os.path.join(ctx.libwebrtc_dir,'NOTICE'),os.path.join(report,'WRAPPER-NOTICE.txt'))
    with open(os.path.join(report,'target-report-complete.json'),'w',encoding='utf-8') as f:
        review_json.dump({'exactTarget':target,'mode':'__REVIEW_MODE__','noticeGenerated':True},f,indent=2)
    if '__REVIEW_MODE__' == 'original':
        raise RuntimeError('ORIGINAL_NOTICE_ONLY: exact target report created; intentionally no compile')
    if evidence:
        raise RuntimeError('Codec dependency gate blocked compile; review codec-gate.json (including possible nominal targets)')
    # No tests/tool/media targets compiled; only exact package shared library.
    ninja(ctx, out, ['libwebrtc'])"""
    section=replace_once(section,old,new.replace('__REVIEW_MODE__',mode))
    patched=content[:start]+section+content[end:]
    ast.parse(patched)
    original.write_text(patched,encoding="utf-8",newline="\n")
    print("Patched only the pinned Windows libwebrtc build path. No compile performed.")
if __name__=="__main__":main()
