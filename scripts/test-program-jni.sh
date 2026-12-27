#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
java_home="${JAVA_HOME:-$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")}"
plugin="$root/apps/mobile/plugins/tes_program_audio/android/src/main"
audio="$root/native/audio"
"${CXX:-c++}" -std=c++17 -shared -fPIC -O2 -Wall -Wextra -Werror \
  -I"$java_home/include" -I"$java_home/include/linux" -I"$audio" \
  "$plugin/cpp/program_jni.cpp" "$audio/tour_program_session.cpp" \
  "$audio/studio_pcm_bridge.cpp" "$audio/studio_mixer.cpp" -o "$tmp/libtes_program_audio.so"
javac -d "$tmp" "$plugin/java/org/tourexperience/studio/program/NativeProgram.java" "$root/tests/android/NativeProgramTest.java"
java -Djava.library.path="$tmp" -cp "$tmp" org.tourexperience.studio.program.NativeProgramTest
