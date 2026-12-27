#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
"${CXX:-c++}" -std=c++17 -O2 -Wall -Wextra -Werror \
  "$root/native/audio/program_mixer.cpp" \
  "$root/tests/native/program_mixer_test.cpp" -o "$tmp/program_mixer_test"
"$tmp/program_mixer_test"

"${CXX:-c++}" -std=c++17 -O2 -Wall -Wextra -Werror \
  "$root/native/audio/studio_mixer.cpp" \
  "$root/native/audio/studio_pcm_bridge.cpp" \
  "$root/tests/native/studio_mixer_test.cpp" -o "$tmp/studio_mixer_test"
"$tmp/studio_mixer_test"

"${CXX:-c++}" -std=c++17 -O2 -Wall -Wextra -Werror \
  "$root/native/audio/studio_mixer.cpp" \
  "$root/native/audio/studio_pcm_bridge.cpp" \
  "$root/native/audio/tour_program_session.cpp" \
  "$root/tests/native/tour_program_session_test.cpp" -o "$tmp/tour_program_session_test"
"$tmp/tour_program_session_test"
