#!/bin/sh
# Java source compilation only. No Gradle app build, signing, APK/AAB or
# physical device claims. If the hosted runner lacks Android SDK, report it.
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
android_sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$android_sdk" ] || [ ! -f "$android_sdk/platforms/android-36/android.jar" ]; then
  echo "ANDROID_SOURCE_NOT_COMPILED: Android API 36 jar unavailable"
  exit 0
fi
flutter_sdk="$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")"
embedding="$(find "$flutter_sdk/bin/cache/artifacts/engine" -name flutter.jar -print -quit 2>/dev/null || true)"
if [ -z "$embedding" ]; then
  # Official SDK engine tooling only, no app build.
  flutter precache --android
  embedding="$(find "$flutter_sdk/bin/cache/artifacts/engine" -name flutter.jar -print -quit 2>/dev/null || true)"
fi
if [ -z "$embedding" ]; then
  echo "ANDROID_SOURCE_NOT_COMPILED: Flutter embedding jar unavailable"
  exit 0
fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/apps/mobile/plugins/tes_program_audio/android/src/main/java/org/tourexperience/studio/program"
javac -source 8 -target 8 -Xlint:-options -cp "$android_sdk/platforms/android-36/android.jar:$embedding" \
  -d "$tmp" "$src/NativeProgram.java" "$src/TesProgramAudioPlugin.java" "$src/GuideAudioService.java"
echo "PASS: Android plugin Java source compiled against SDK and Flutter embedding; no app/NDK build or device test."
