#!/usr/bin/env bash
# Generate an Android Flutter project from the official SDK template and overlay CassetteDrop's native source.
set -euo pipefail
SOURCE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SOURCE/.." && pwd)"
OUT="${CASSETTEDROP_FLUTTER_OUT:-$SOURCE/output}"
PROJECT="${CASSETTEDROP_FLUTTER_PROJECT:-$(mktemp -d)/mobile}"
mkdir -p "$OUT"
if [[ -e "$PROJECT/android" ]]; then
  echo "Build workspace already contains Android sources. Set CASSETTEDROP_FLUTTER_PROJECT to a fresh directory." >&2
  exit 1
fi
flutter create --platforms=android --org=com.cassettedrop --project-name=mobile --no-pub "$PROJECT"
# Remove only the disposable Flutter sample source from the newly generated build directory.
rm -rf "$PROJECT/lib" "$PROJECT/test"
rm -f "$PROJECT/analysis_options.yaml"
if [[ -f "$SOURCE/analysis_options.yaml" ]]; then cp "$SOURCE/analysis_options.yaml" "$PROJECT/analysis_options.yaml"; fi
cp -a "$SOURCE/lib" "$PROJECT/lib"
cp "$SOURCE/pubspec.yaml" "$PROJECT/pubspec.yaml"
if [[ -f "$SOURCE/pubspec.lock" ]]; then cp "$SOURCE/pubspec.lock" "$PROJECT/pubspec.lock"; fi
if [[ -d "$SOURCE/test" ]]; then cp -a "$SOURCE/test" "$PROJECT/test"; fi
if [[ -d "$SOURCE/assets" ]]; then cp -a "$SOURCE/assets" "$PROJECT/assets"; fi
cp -a "$SOURCE/android-overlay/app/src/main/." "$PROJECT/android/app/src/main/"
mkdir -p "$PROJECT/android/app/src/main/res/drawable"
if [[ ! -f "$PROJECT/android/app/src/main/res/drawable/cassette_icon.png" ]]; then cp "$ROOT/dist/icon-192.png" "$PROJECT/android/app/src/main/res/drawable/cassette_icon.png"; fi
python3 - "$PROJECT" <<'PY'
from pathlib import Path
import sys
project=Path(sys.argv[1])
p=project/'android/app/build.gradle.kts'
if not p.exists():
    p=project/'android/app/build.gradle'
s=p.read_text()
if 'minSdk = flutter.minSdkVersion' in s:
    s=s.replace('minSdk = flutter.minSdkVersion','minSdk = 26')
elif 'minSdkVersion flutter.minSdkVersion' in s:
    s=s.replace('minSdkVersion flutter.minSdkVersion','minSdkVersion 26')
elif 'minSdkVersion = flutter.minSdkVersion' in s:
    s=s.replace('minSdkVersion = flutter.minSdkVersion','minSdkVersion = 26')
else:
    raise SystemExit('Unexpected generated Android template minSdk setting; inspect before build.')
p.write_text(s)
PY
cd "$PROJECT"
flutter pub get
python3 "$SOURCE/collect-native-notices.py" "$PROJECT" "$SOURCE"
flutter analyze --no-fatal-infos --no-fatal-warnings
if [[ -d test ]] && find test -type f -name '*_test.dart' | grep -q .; then flutter test; fi
# Actual Flutter Home-widget review captures; kept outside the APK asset tree.
# The ordinary test run intentionally skips golden generation.
flutter test --dart-define=CASSETTE_THEME_REVIEW=true --update-goldens test/theme_review_test.dart
python3 - "$PROJECT" "$OUT" <<'PY'
from pathlib import Path
from itertools import product
import struct, shutil, sys
project, out = map(Path, sys.argv[1:])
source = project / 'test' / 'goldens'
dest = out / 'theme-review'
expected = {f'theme-review-{mode}-{accent}-{tab}.png' for mode, accent, tab in product(
    ('dark','light'), ('9cefe4','ff2d46','8d47ff','ffff00'), ('share','settings'))}
actual = {p.name for p in source.glob('theme-review-*.png') if p.is_file()}
if actual != expected:
    raise SystemExit(f'Theme review count/name mismatch: missing={sorted(expected-actual)}, extra={sorted(actual-expected)}')
dest.mkdir(parents=True, exist_ok=True)
for name in sorted(expected):
    p = source / name
    data = p.read_bytes()
    if len(data) < 1024 or data[:8] != b'\x89PNG\r\n\x1a\n' or data[12:16] != b'IHDR':
        raise SystemExit(f'Invalid or empty review image: {name}')
    if struct.unpack('>II', data[16:24]) != (390,844):
        raise SystemExit(f'Unexpected actual test render dimensions: {name}')
    shutil.copyfile(p, dest / name)
    print(f'Flutter review {name}: 390x844, {len(data)} bytes')
(dest / 'README.txt').write_text(
    'Actual Flutter test-rendered Home Share/Settings widgets at 390x844 logical pixels. '
    'Disconnected fixture; not an Android hardware screenshot, no network or peer data. '
    'These PNG files are CI review artifacts, not bundled app assets.\n')
PY
# Test APK: signed by the standard Flutter template's debug key, never a production signing key.
flutter build apk --release --target-platform android-arm64 --split-per-abi
APK="$PROJECT/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
test -s "$APK"
cp "$APK" "$OUT/CassetteDrop-Flutter-Android-arm64.apk"
if [[ -f "$PROJECT/pubspec.lock" ]]; then cp "$PROJECT/pubspec.lock" "$OUT/pubspec.lock"; fi
(cd "$OUT" && sha256sum CassetteDrop-Flutter-Android-arm64.apk > checksums.txt)
unzip -t "$OUT/CassetteDrop-Flutter-Android-arm64.apk" >/dev/null
unzip -p "$APK" assets/flutter_assets/assets/third_party_notices.txt | cmp - "$PROJECT/assets/third_party_notices.txt"
cp "$PROJECT/assets/third_party_notices.txt" "$OUT/THIRD_PARTY_NOTICES.txt"
cp "$ROOT/LICENSE" "$OUT/LICENSE.txt"
if [[ -n "${ANDROID_HOME:-}" ]]; then
 VERIFY="$(find "$ANDROID_HOME/build-tools" -type f -name apksigner | sort -V | tail -1)"
 if [[ -x "$VERIFY" ]]; then "$VERIFY" verify --verbose --print-certs "$OUT/CassetteDrop-Flutter-Android-arm64.apk" >"$OUT/signature.txt"; fi
fi
echo "Test Android APK built in $OUT"
