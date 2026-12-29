#!/usr/bin/env bash
# Compile v1.0.2 Android TWA with official Android platform 35, build-tools 35,
# and AndroidX AAR dependencies from the pinned Maven artifact list.
set -euo pipefail
cd "$(dirname "$0")"
base="${CASSETTE_ANDROID_BUILD_ROOT:-$(cd .. && pwd)}"
sdk="${ANDROID_PLATFORM_JAR:-$base/sdk/android-35/android.jar}"
bt="${ANDROID_BUILD_TOOLS:-$base/sdk/android-15}"
deps="${ANDROID_DEPS:-$base/deps}"
out=build
mkdir -p "$out/r" "$out/classes" "$out/resdeps"
"$bt/aapt2" compile --dir app/src/main/res -o "$out/res.zip"
res_args=()
for name in browser core annotation-experimental; do
  mkdir -p "$out/resdeps/$name"
  unzip -oq "$deps/$name.aar" 'res/*' -d "$out/resdeps/$name"
  "$bt/aapt2" compile --dir "$out/resdeps/$name/res" -o "$out/$name-res.zip"
  res_args+=(-R "$out/$name-res.zip")
done
"$bt/aapt2" link -I "$sdk" --manifest app/src/main/AndroidManifest.xml --java "$out/r" --extra-packages androidx.browser:androidx.core:androidx.annotation.experimental --auto-add-overlay -o "$out/un-aligned.apk" "${res_args[@]}" -R "$out/res.zip"
find app/src/main/java "$out/r" -name '*.java' -print > "$out/sources.txt"
if command -v javac >/dev/null; then compiler=(javac);else compiler=(java -m jdk.compiler/com.sun.tools.javac.Main);fi
cp="$sdk"; for jar in "$deps"/*.jar; do cp="$cp:$jar"; done
"${compiler[@]}" -source 8 -target 8 -classpath "$cp" -d "$out/classes" @"$out/sources.txt"
find "$out/classes" -name '*.class' -print > "$out/classes.txt"
"$bt/d8" --min-api 26 --lib "$sdk" --output "$out" @"$out/classes.txt" "$deps"/{browser,core,collection,concurrent-futures,interpolator,lifecycle-runtime,lifecycle-common,arch-core-common,versionedparcelable,listenablefuture,annotation,annotation-experimental}.jar
(cd "$out" && zip -q -u un-aligned.apk classes*.dex)
"$bt/zipalign" -f -p 4 "$out/un-aligned.apk" "$out/CassetteDrop-unsigned.apk"
printf 'Unsigned aligned APK: %s/%s\n' "$PWD" "$out/CassetteDrop-unsigned.apk"
printf 'Sign separately using your own private Android key; do not store keys in this source tree.\n'

