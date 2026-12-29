#!/usr/bin/env python3
"""Collect resolved Dart/Flutter package notices without claiming native SDK completeness.
Called only inside a generated disposable Flutter project after flutter pub get.
"""
import json
from pathlib import Path
from urllib.parse import urlparse, unquote
import sys

project = Path(sys.argv[1]).resolve()
source = Path(sys.argv[2]).resolve()
config = project / '.dart_tool' / 'package_config.json'
lock = project / 'pubspec.lock'
root = source.parent
if not config.is_file() or not lock.is_file():
    raise SystemExit('Resolve dependencies first; no lock/package config.')
original = root / 'LICENSE'
if not original.is_file():
    raise SystemExit('CassetteDrop project LICENSE missing')
project.joinpath('LICENSE').write_bytes(original.read_bytes())
parts = [
    'CassetteDrop — source license and resolved package notices\n'
    'The MIT project license is not a license for all third-party components.\n'
    'The following text reproduces the notice files found in the actual resolved\n'
    'Flutter/Dart packages (including development/platform alternatives). The\n'
    'Flutter tool also includes its engine/dependency NOTICES or NOTICES.Z.\n'
    'Native WebRTC SDK, Android Maven/AAR dependencies, Microsoft CRT and NSIS\n'
    'require separate version-specific review; this generated list is not a\n'
    'complete native binary inventory or a representation of their licenses.\n',
    'CassetteDrop — LICENSE\n' + original.read_text(encoding='utf-8'),
]
missing = []
versions = {}
name = None
for ln in lock.read_text(encoding='utf-8').splitlines():
    if ln.startswith('  ') and not ln.startswith('   ') and ln.rstrip().endswith(':'):
        name = ln.strip()[:-1]
    elif ln.startswith('    version:') and name:
        versions[name] = ln.split(':',1)[1].strip().strip('"').strip("'")
for item in sorted(json.loads(config.read_text())['packages'], key=lambda x:x['name']):
    pkg = item['name']
    if pkg == 'cassettedrop_native':
        continue
    parsed=urlparse(item['rootUri'])
    if parsed.scheme == 'file':
        path=Path(unquote(parsed.path))
        # Dart package_config uses file:///C:/... on Windows.
        if sys.platform == 'win32' and len(parsed.path)>3 and parsed.path[2]==':':
            path=Path(unquote(parsed.path[1:]))
    elif not parsed.scheme:
        path=(config.parent/unquote(parsed.path)).resolve()
    else:
        raise SystemExit('Unsupported package root URI scheme')
    names = []
    for p in sorted(path.iterdir()):
        if p.is_file() and p.name.upper().split('.')[0] in {'LICENSE','LICENCE','NOTICE','COPYING','PATENTS','COPYRIGHT'}:
            names.append(p)
    if not any(p.name.upper().split('.')[0] in {'LICENSE','LICENCE','COPYING'} for p in names):
        missing.append(pkg)
    if pkg == 'flutter_webrtc':
        extra=path/'third_party'/'svpng'/'LICENSE'
        if extra.is_file(): names.append(extra)
        else: missing.append('flutter_webrtc/third_party/svpng')
    for p in names:
        content = p.read_text(encoding='utf-8',errors='strict')
        parts.append(f'{pkg} {versions.get(pkg,"SDK/unknown")} — {p.relative_to(path).as_posix()}\n{content}')
extra_dir=source/'notices'
if extra_dir.is_dir():
    for extra in sorted(extra_dir.iterdir()):
        if extra.is_file() and extra.suffix.lower() in {'.txt','.md'}:
            parts.append('Reviewed native supplemental notice — '+extra.name+'\n'+extra.read_text(encoding='utf-8'))
parts.append('Packages without a root LICENSE/LICENCE/COPYING file (review before distributing):\n'+'\n'.join(missing))
out=project/'assets'/'third_party_notices.txt'
out.parent.mkdir(exist_ok=True)
out.write_text('\n\n'+'\n\n===================================================================\n\n'.join(parts),encoding='utf-8')
if not out.stat().st_size:
    raise SystemExit('Empty notice output')
pubspec=project/'pubspec.yaml'
s=pubspec.read_text(encoding='utf-8')
line='    - assets/third_party_notices.txt'
if line not in s:
    target='    - assets/cassette-logo.png'
    if s.count(target)!=1:
        raise SystemExit('Generated Flutter asset list changed; inspect')
    pubspec.write_text(s.replace(target,target+'\n'+line),encoding='utf-8')
print(f'Collected resolved package notice files; {len(missing)} packages require manual license review.')
