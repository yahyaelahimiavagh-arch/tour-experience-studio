#include "../../native/audio/studio_mixer.h"
#include "../../native/audio/studio_pcm_bridge.h"

#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <limits>

namespace {
constexpr std::size_t kFrames = 480;
bool near(float value, float expected, float tolerance = 0.005f) {
  return std::fabs(value - expected) <= tolerance;
}
}

int main() {
  std::array<float, kFrames> mic{}, a{}, b{}, out{};
  a.fill(0.2f);
  b.fill(0.6f);
  tes::StudioMixer mixer;
  tes::StudioControls controls;
  controls.soundtrack_gain = 0.5f;
  mixer.set_controls(controls);
  tes::StudioMeters result;
  for (int i = 0; i < 35; ++i)
    result = mixer.process(nullptr, a.data(), b.data(), out.data(), kFrames);
  assert(near(out.back(), 0.1f));
  assert(near(result.deck_b_weight, 0.0f));
  // Sample-counted linear 100 ms crossfade; about halfway after 50 ms.
  mixer.crossfade_to(1.0f, 100.0f);
  for (int i = 0; i < 5; ++i)
    result = mixer.process(nullptr, a.data(), b.data(), out.data(), kFrames);
  assert(near(result.deck_b_weight, 0.5f));
  assert(near(out.back(), 0.2f));
  for (int i = 0; i < 5; ++i)
    result = mixer.process(nullptr, a.data(), b.data(), out.data(), kFrames);
  assert(near(result.deck_b_weight, 1.0f));
  assert(near(out.back(), 0.3f));
  mixer.crossfade_to(0.0f, 100.0f);
  result = mixer.process(nullptr, a.data(), b.data(), out.data(), kFrames);
  const float before = result.deck_b_weight;
  mixer.crossfade_to(1.0f, 100.0f);
  result = mixer.process(nullptr, a.data(), b.data(), out.data(), kFrames);
  assert(result.deck_b_weight > before && result.deck_b_weight < 1.0f);
  // Voice activity, hold and return.
  mic.fill(0.12f);
  for (int i = 0; i < 25; ++i)
    result = mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
  assert(result.speech_active && result.duck_envelope < 0.24f);
  assert(near(out.back(), 0.12f + 0.6f * 0.5f * controls.duck_gain, 0.015f));
  mic.fill(0.0f);
  result = mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
  assert(result.speech_active);
  for (int i = 0; i < 180; ++i)
    result = mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
  assert(!result.speech_active && result.duck_envelope > 0.97f);
  // Independent immediate mute and anti-clipping with loud simultaneous inputs.
  controls.soundtrack_muted = true;
  mixer.set_controls(controls);
  mic.fill(0.35f);
  result = mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
  assert(near(out.back(), 0.35f));
  assert(result.applied_music_gain == 0.0f);
  controls.soundtrack_muted = false;
  controls.mic_muted = true;
  controls.ducking = false;
  mixer.set_controls(controls);
  for (int i = 0; i < 180; ++i)
    result = mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
  assert(!result.speech_active && near(out.back(), 0.3f));
  controls.mic_muted = false;
  controls.mic_gain = 2.0f;
  controls.soundtrack_gain = 1.0f;
  mixer.set_controls(controls);
  mic.fill(0.9f);
  b.fill(0.9f);
  for (int i = 0; i < 30; ++i) {
    result = mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
    for (float value : out) assert(std::fabs(value) <= 0.950001f);
  }
  assert(result.protection_gain < 0.1f);
  mic[0] = std::numeric_limits<float>::quiet_NaN();
  mixer.process(mic.data(), a.data(), b.data(), out.data(), kFrames);
  assert(std::isfinite(out[0]));
  std::cout << "PASS: Studio crossfade, retarget, speech ducking, hold, independent mute, voice priority and meters.\n";

  // The future native capture callback can use PCM16 without file I/O.
  tes_studio* handle = tes_studio_create();
  assert(handle != nullptr);
  std::array<int16_t, kFrames> pcm{}, mixed{};
  pcm.fill(8192);
  tes_studio_controls c{1.0f, 0.0f, 1.0f, 1.0f, 0.22f, 1, 0, 0};
  tes_studio_set_controls(handle, &c);
  tes_studio_meters meters{};
  for (int i = 0; i < 40; ++i) {
    assert(tes_studio_process_10ms(handle, pcm.data(), nullptr, nullptr, mixed.data(), &meters) == 0);
  }
  assert(std::abs(mixed.back() - 8192) < 32);
  assert(meters.processed_frames == 40 * kFrames);
  assert(tes_studio_process_10ms(handle, nullptr, nullptr, nullptr, nullptr, nullptr) == -1);
  tes_studio_destroy(handle);
  std::cout << "PASS: stable PCM16 10 ms boundary and sample conversion.\n";
}
