from itertools import product
from pathlib import Path
import os, shutil, struct

root=Path(os.environ['RUNNER_TEMP'])
source=root/'theme-review-fixture'/'test'/'goldens'
out=root/'theme-review-output'
width,height=int(os.environ['EXPECT_WIDTH']),int(os.environ['EXPECT_HEIGHT'])
expected={f'theme-review-{mode}-{accent}-{tab}.png' for mode,accent,tab in product(
    ('dark','light'),('9cefe4','ff2d46','8d47ff','ffff00'),('share','settings'))}
actual={p.name for p in source.glob('theme-review-*.png') if p.is_file()}
if actual != expected:
    raise SystemExit(f'Unexpected rendered image set: missing={sorted(expected-actual)}, extra={sorted(actual-expected)}')
out.mkdir(exist_ok=False)
for name in sorted(expected):
    path=source/name
    data=path.read_bytes()
    if len(data)<1024 or data[:8]!=b'\x89PNG\r\n\x1a\n' or data[12:16]!=b'IHDR':
        raise SystemExit(f'Invalid PNG {name}')
    if struct.unpack('>II',data[16:24]) != (width,height):
        raise SystemExit(f'Wrong review viewport {name}')
    shutil.copyfile(path,out/name)
    print(f'ACTUAL_FLUTTER_RENDER {name} {width}x{height} {len(data)} bytes')
(out/'README.txt').write_text(
    f'Actual Flutter test render of real disconnected Home Share and Settings widgets, {width}x{height}. '
    'Runner-local fonts loaded for readability; not a physical device screenshot. '
    'No app packages, fonts, connection data or files included.\n')
