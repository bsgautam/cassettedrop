#!/usr/bin/env bash
# Build an unsigned APK with installed official Android SDK 35 / build tools 35.
set -euo pipefail
cd "$(dirname "$0")"
: "${ANDROID_SDK_ROOT:?Set ANDROID_SDK_ROOT to your Android SDK directory}"
sdk="$ANDROID_SDK_ROOT/platforms/android-35/android.jar"
bt="$ANDROID_SDK_ROOT/build-tools/35.0.0"
out=build
mkdir -p "$out/r" "$out/classes"
"$bt/aapt2" compile --dir app/src/main/res -o "$out/res.zip"
"$bt/aapt2" link -I "$sdk" --manifest app/src/main/AndroidManifest.xml --java "$out/r" -o "$out/un-aligned.apk" "$out/res.zip"
find app/src/main/java "$out/r" -name '*.java' -print > "$out/sources.txt"
javac -source 8 -target 8 -classpath "$sdk" -d "$out/classes" @"$out/sources.txt"
find "$out/classes" -name '*.class' -print > "$out/classes.txt"
"$bt/d8" --min-api 26 --lib "$sdk" --output "$out" @"$out/classes.txt"
(cd "$out" && zip -q -u un-aligned.apk classes.dex)
"$bt/zipalign" -f -p 4 "$out/un-aligned.apk" "$out/CassetteDrop-unsigned.apk"
printf 'Unsigned aligned APK: %s/%s\n' "$PWD" "$out/CassetteDrop-unsigned.apk"
printf 'Sign using apksigner and your own key before installing.\n'
