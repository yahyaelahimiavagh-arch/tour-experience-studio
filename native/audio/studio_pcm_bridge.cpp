#include "studio_pcm_bridge.h"
#include "studio_mixer.h"

#include <array>
#include <algorithm>
#include <cmath>
#include <new>

struct tes_studio {
  tes::StudioMixer mixer;
  std::array<float, 480> mic{}, a{}, b{}, out{};
};

extern "C" tes_studio* tes_studio_create(void) {
  return new (std::nothrow) tes_studio;
}
extern "C" void tes_studio_destroy(tes_studio* handle) { delete handle; }
extern "C" void tes_studio_set_controls(tes_studio* handle, const tes_studio_controls* controls) {
  if (!handle || !controls) return;
  handle->mixer.set_controls({
    controls->mic_gain, controls->soundtrack_gain, controls->deck_a_gain,
    controls->deck_b_gain, controls->duck_gain, controls->ducking != 0,
    controls->mic_muted != 0, controls->soundtrack_muted != 0,
  });
}
extern "C" void tes_studio_crossfade(tes_studio* handle, float weight, float duration_ms) {
  if (handle) handle->mixer.crossfade_to(weight, duration_ms);
}
extern "C" void tes_studio_reset(tes_studio* handle) {
  if (handle) handle->mixer.reset();
}

extern "C" int tes_studio_process_10ms(tes_studio* h, const int16_t* mic,
    const int16_t* deck_a, const int16_t* deck_b, int16_t* output,
    tes_studio_meters* meters) {
  if (!h || !output) return -1;
  for (std::size_t i = 0; i < 480; ++i) {
    h->mic[i] = mic ? static_cast<float>(mic[i]) / 32768.0f : 0.0f;
    h->a[i] = deck_a ? static_cast<float>(deck_a[i]) / 32768.0f : 0.0f;
    h->b[i] = deck_b ? static_cast<float>(deck_b[i]) / 32768.0f : 0.0f;
  }
  const auto result = h->mixer.process(h->mic.data(), h->a.data(), h->b.data(),
                                        h->out.data(), h->out.size());
  for (std::size_t i = 0; i < 480; ++i) {
    const float rounded = std::round(h->out[i] * 32768.0f);
    output[i] = static_cast<int16_t>(std::clamp(rounded, -32768.0f, 32767.0f));
  }
  if (meters) {
    *meters = {result.voice_rms, result.output_peak, result.duck_envelope,
      result.applied_music_gain, result.deck_b_weight, result.protection_gain,
      result.speech_active ? 1 : 0, result.processed_frames};
  }
  return 0;
}
