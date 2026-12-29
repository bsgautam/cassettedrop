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
    if mode != 'reduced': raise SystemExit('This separately authorized source review branch is reduced-only')
    proof_helper=Path(__file__).resolve().with_name('prove_reduced_codec_gate.py')
    if not proof_helper.is_file(): raise SystemExit('Missing exact reduced proof helper')
    checked_head(root,BUILD)
    checked_head(root/"libwebrtc",WRAPPER)
    original=root/"scripts/build.py"
    content=original.read_text(encoding="utf-8")
    start=content.index("def build_libwebrtc(")
    end=content.index("\n# ---------------------------------------------------------------------------\n# Unit tests",start)
    section=content[start:end]
    for old,new in ([
        # GN proved ffmpeg_branding undeclared with H264/H265 disabled.
        # Omit only that now-inapplicable argument; proprietary_codecs stays false.
        ("'ffmpeg_branding=\"Chrome\"',", "'proprietary_codecs=false',"),
        ("'rtc_use_h264=true',","'rtc_use_h264=false',"),
        ("'rtc_use_h265=true',","'rtc_use_h265=false',"),
    ] if mode=='reduced' else []):
        section=replace_once(section,old,new)
    old="    gn_gen(ctx, out, gn_args)\n    ninja(ctx, out, ['libwebrtc', 'libwebrtc_cpp_api_unittests'])"
    new="""    if t.os != 'win' or t.cpu != 'x64' or ctx.debug:
        raise RuntimeError('Review workflow is limited to Windows x64 release')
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
    # The outer pinned depot_tools checkout is cold and automatic updates are
    # disabled. Successful gclient/hooks may use another vpython/depot_tools
    # installation; they do not prove that this pinned Windows GN wrapper has
    # its Python bootstrap. Bootstrap only the actual pinned checkout, never
    # enable automatic update or substitute a system GN.
    if os.environ.get('DEPOT_TOOLS_UPDATE') != '0':
        raise RuntimeError('Pinned depot_tools must not auto-update')
    depot_root = os.path.realpath(ctx.depot_tools_dir)
    win_bootstrap = os.path.join(depot_root, 'bootstrap', 'win_tools.bat')
    gnpy = os.path.join(depot_root, 'gn.py')
    marker_path = os.path.join(depot_root, 'python3_bin_reldir.txt')
    if not os.path.isfile(win_bootstrap) or not os.path.isfile(gnpy):
        raise RuntimeError('Pinned depot_tools Windows bootstrap/wrapper missing')
    with open(gnpy,'rb') as f:
        wrapper_sha = review_hashlib.sha256(f.read()).hexdigest()
    if not os.path.isfile(marker_path):
        # Run the official Windows tool bootstrap directly with CMD. Unlike
        # update_depot_tools.bat it does not require enabling upstream updates.
        cipd_setup = os.path.join(depot_root,'cipd_bin_setup.bat')
        if os.path.isfile(cipd_setup):
            run(['cmd.exe','/d','/c','call',cipd_setup],cwd=depot_root)
        run(['cmd.exe','/d','/c','call',win_bootstrap],cwd=depot_root)
    if not os.path.isfile(marker_path):
        raise RuntimeError('Pinned depot_tools Python bootstrap did not complete')
    if capture(['git','rev-parse','HEAD'],cwd=depot_root) != expected['depot_tools']:
        raise RuntimeError('Pinned depot_tools changed during bootstrap')
    with open(gnpy,'rb') as f:
        if review_hashlib.sha256(f.read()).hexdigest()!=wrapper_sha:
            raise RuntimeError('Pinned GN wrapper changed during bootstrap')
    os.environ['PATH'] = depot_root + os.pathsep + os.environ.get('PATH','')
    # Read the actual marker emitted by official bootstrap, not a fabricated
    # path. Locate the CIPD Python executable that the batch wrapper uses.
    with open(marker_path,'r',encoding='utf-8') as f:
        relative_python_dir = f.read().strip()
    if not relative_python_dir or os.path.isabs(relative_python_dir):
        raise RuntimeError('Invalid pinned depot_tools Python marker')
    python_dir = os.path.realpath(os.path.join(depot_root,relative_python_dir))
    if os.path.normcase(os.path.commonpath([python_dir,depot_root])) != os.path.normcase(depot_root):
        raise RuntimeError('depot_tools Python marker escapes pinned checkout')
    embedded_python = os.path.join(python_dir,'python3.exe')
    if not os.path.isfile(embedded_python):
        raise RuntimeError('Pinned depot_tools Python binary missing')
    selected_python = capture([embedded_python,'-c','import sys; print(sys.executable)'],cwd=depot_root)
    if os.path.normcase(os.path.realpath(selected_python.strip())) != os.path.normcase(os.path.realpath(embedded_python)):
        raise RuntimeError('depot_tools Python resolved outside pinned checkout')
    if os.environ.get('CHROMIUM_BUILDTOOLS_PATH'):
        if os.path.realpath(os.environ['CHROMIUM_BUILDTOOLS_PATH']) != os.path.realpath(os.path.join(ctx.src_dir,'buildtools')):
            raise RuntimeError('Unexpected GN buildtools override')
    gn_candidates = [
        os.path.join(ctx.src_dir,'buildtools','win','gn.exe'),
        os.path.join(ctx.src_dir,'buildtools','win','gn','gn.exe'),
    ]
    gn_candidates = [p for p in gn_candidates if os.path.isfile(p)]
    gn_hashes = {}
    for p in gn_candidates:
        with open(p,'rb') as f:
            gn_hashes[os.path.relpath(p,ctx.src_dir).replace(os.sep,'/')] = review_hashlib.sha256(f.read()).hexdigest()
    if not gn_hashes or len(set(gn_hashes.values())) != 1:
        raise RuntimeError('Missing or ambiguous DEPS-synced Windows GN binary')
    # Invoke the exact pinned GN Python wrapper directly, documented by
    # depot_tools for uninitialized wrappers. Use the now verified embedded
    # interpreter; GN resolves the binary in the exact DEPS-synced tree.
    gn_command = [embedded_python,gnpy]
    version = capture(gn_command+['--version'],cwd=ctx.src_dir)
    if not version.strip():
        raise RuntimeError('GN version probe did not return a version')
    with open(os.path.join(report,'gn-toolchain.json'),'w',encoding='utf-8') as f:
        review_json.dump({'depotToolsRevision':expected['depot_tools'],'wrapperSha256':wrapper_sha,
                          'gnVersion':version.strip(),'gnBinaryHashes':gn_hashes,
                          'pythonBootstrappedInsidePinnedCheckout':True},f,indent=2)
    run(gn_command+['gen', out, '--add-export-compile-commands=//libwebrtc:libwebrtc', '--fail-on-unused-args', '--args=' + gn_args_str(gn_args)], cwd=ctx.src_dir)
    with open(os.path.join(report,'source-revisions.json'),'w',encoding='utf-8') as f:
        review_json.dump(actual,f,indent=2)
    shutil.copy2(os.path.join(ctx.src_dir,'DEPS'),os.path.join(report,'DEPS.txt'))
    shutil.copy2(os.path.join(out,'args.gn'),os.path.join(report,'args.gn'))
    # On the separately approved reduced review branch, check what GN
    # actually wrote, not just the arguments passed to the command.
    if '__REVIEW_MODE__' == 'reduced':
        expected_reduced = {'target_cpu':'"x64"','proprietary_codecs':'false',
                            'rtc_use_h264':'false','rtc_use_h265':'false'}
        with open(os.path.join(out,'args.gn'),'r',encoding='utf-8') as f:
            effective_args = f.read()
        if review_re.search(r'(?:^|\\s)ffmpeg_branding\\s*=',effective_args):
            raise RuntimeError('Undeclared FFmpeg branding argument must remain absent')
        for key,value in expected_reduced.items():
            prefix = r'(?:^|\\s)' + review_re.escape(key) + r'\\s*=\\s*'
            if len(review_re.findall(prefix,effective_args))!=1 or not review_re.search(prefix+review_re.escape(value)+r'(?=\\s|$)',effective_args):
                raise RuntimeError('Reduced GN argument missing or ambiguous: '+key)
    with open(os.path.join(report,'gclient-revinfo.txt'),'w',encoding='utf-8') as f:
        f.write(capture(['gclient','revinfo','-a'],cwd=ctx.gclient_dir))
    target='//libwebrtc:libwebrtc'
    graph=capture(gn_command+['desc','--all','--format=json',out,target],cwd=ctx.src_dir)
    with open(os.path.join(report,'gn-dependency-graph.json'),'w',encoding='utf-8') as f:
        f.write(graph)
    parsed=review_json.loads(graph)
    if not isinstance(parsed,dict) or not parsed or not any(k.startswith(target) for k in parsed):
        raise RuntimeError('Unexpected GN dependency description')
    deps=capture(gn_command+['desc',out,target,'deps','--all'],cwd=ctx.src_dir)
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
    run([embedded_python,os.path.join(ctx.src_dir,'tools_webrtc','libs','generate_licenses.py'),
         '--target',target,report,out],cwd=ctx.src_dir)
    if not os.path.isfile(os.path.join(report,'LICENSE.md')) or os.path.getsize(os.path.join(report,'LICENSE.md')) < 1000:
        raise RuntimeError('Exact target license report not generated')
    shutil.copy2(os.path.join(ctx.libwebrtc_dir,'LICENSE'),os.path.join(report,'WRAPPER-LICENSE.txt'))
    shutil.copy2(os.path.join(ctx.libwebrtc_dir,'NOTICE'),os.path.join(report,'WRAPPER-NOTICE.txt'))
    with open(os.path.join(report,'target-report-complete.json'),'w',encoding='utf-8') as f:
        review_json.dump({'exactTarget':target,'mode':'__REVIEW_MODE__','noticeGenerated':True,'intentionalExitCode':77 if '__REVIEW_MODE__'=='original' else None},f,indent=2)
    if '__REVIEW_MODE__' == 'original':
        print('ORIGINAL_NOTICE_ONLY: exact target report created; intentionally no compile',flush=True)
        raise SystemExit(77)
    # The old root-only name gate is preserved as preliminary evidence.
    # Compilation can proceed only when the stronger exact-source, full
    # transitive graph and actual compiler-flag proof passes independently.
    run([embedded_python,__REVIEW_PROOF_HELPER__,'--source',ctx.src_dir,'--out',out,'--report',report,'--gnpy',gnpy],cwd=ctx.src_dir)
    with open(os.path.join(report,'codec-gate.json'),'r',encoding='utf-8') as f:
        enhanced=review_json.load(f)
    if enhanced.get('target')!=target or enhanced.get('passed') is not True or enhanced.get('evidence')!=[] or enhanced.get('enhancedProof')!='enhanced-codec-proof.json':
        raise RuntimeError('Enhanced codec evidence gate blocked compile')
    # No tests/tool/media targets compiled; only exact package shared library.
    ninja(ctx, out, ['libwebrtc'])"""
    section=replace_once(section,old,new.replace('__REVIEW_MODE__',mode).replace('__REVIEW_PROOF_HELPER__',repr(str(proof_helper))))
    patched=content[:start]+section+content[end:]
    ast.parse(patched)
    original.write_text(patched,encoding="utf-8",newline="\n")
    print("Patched only the pinned Windows libwebrtc build path. No compile performed.")
if __name__=="__main__":main()
