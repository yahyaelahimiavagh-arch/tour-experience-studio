#include "../../native/audio/program_mixer.h"

#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <limits>

int main() {
  constexpr std::size_t kFrames = 480;
  std::array<float, kFrames> mic{}, background{}, output{};
  background.fill(0.2f);
  tes::ProgramMixer mixer;
  tes::MixerState state;
  for (int i = 0; i < 150; ++i)
    state = mixer.process(mic.data(), background.data(), output.data(), kFrames);
  assert(!state.speech_active);
  assert(state.applied_music_gain > 0.65f && state.applied_music_gain < 0.71f);
  const float music_only = output.back();
  mic.fill(0.12f);
  for (int i = 0; i < 25; ++i)
    state = mixer.process(mic.data(), background.data(), output.data(), kFrames);
  assert(state.speech_active);
  assert(state.applied_music_gain < 0.17f);
  assert(std::fabs(output.back() - 0.12f) < music_only);
  mic.fill(0.0f);
  state = mixer.process(mic.data(), background.data(), output.data(), kFrames);
  assert(state.speech_active); // Hold across brief pauses.
  for (int i = 0; i < 160; ++i)
    state = mixer.process(mic.data(), background.data(), output.data(), kFrames);
  assert(!state.speech_active && state.applied_music_gain > 0.65f);

  mixer.set_music_muted(true);
  mic.fill(0.3f);
  state = mixer.process(mic.data(), background.data(), output.data(), kFrames);
  assert(state.applied_music_gain == 0.0f);
  assert(std::fabs(output.back() - 0.3f) < 1e-6f);

  mixer.set_music_muted(false);
  mic.fill(1.0f);
  background.fill(1.0f);
  for (int i = 0; i < 50; ++i) {
    mixer.process(mic.data(), background.data(), output.data(), kFrames);
    for (float value : output) assert(std::fabs(value) <= 0.950001f);
  }
  mic[0] = std::numeric_limits<float>::quiet_NaN();
  mixer.process(mic.data(), background.data(), output.data(), kFrames);
  assert(std::isfinite(output[0]));
  mixer.set_music_muted(true);
  mixer.process(nullptr, nullptr, output.data(), kFrames);
  for (float value : output) assert(value == 0.0f);
  std::cout << "PASS: voice detection, ducking, hold/release, immediate mute, voice priority, peak and finite-value protection.\n";
}
