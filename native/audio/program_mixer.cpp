#include "program_mixer.h"

#include <algorithm>
#include <cmath>

namespace tes {
namespace {
float bounded(float value, float min, float max, float fallback) noexcept {
  return std::isfinite(value) ? std::clamp(value, min, max) : fallback;
}
float sample(float value) noexcept {
  return bounded(value, -1.0f, 1.0f, 0.0f);
}
float coefficient(float milliseconds, float rate) noexcept {
  if (milliseconds <= 0.0f) return 1.0f;
  return 1.0f - std::exp(-1.0f / (milliseconds * 0.001f * rate));
}
}  // namespace

ProgramMixer::ProgramMixer(MixerConfig config) noexcept : config_(config) {
  config_.sample_rate = bounded(config.sample_rate, 8000.0f, 192000.0f, 48000.0f);
  config_.mic_gain = bounded(config.mic_gain, 0.0f, 2.0f, 1.0f);
  config_.music_gain = bounded(config.music_gain, 0.0f, 1.0f, 0.7f);
  config_.duck_gain = bounded(config.duck_gain, 0.0f, 1.0f, 0.22f);
  config_.vad_rms = bounded(config.vad_rms, 0.001f, 1.0f, 0.018f);
  config_.attack_ms = bounded(config.attack_ms, 0.0f, 3000.0f, 35.0f);
  config_.release_ms = bounded(config.release_ms, 0.0f, 10000.0f, 300.0f);
  config_.hold_ms = bounded(config.hold_ms, 0.0f, 5000.0f, 180.0f);
  config_.output_ceiling = bounded(config.output_ceiling, 0.1f, 1.0f, 0.95f);
  attack_ = coefficient(config_.attack_ms, config_.sample_rate);
  release_ = coefficient(config_.release_ms, config_.sample_rate);
  hold_samples_ = static_cast<std::uint64_t>(config_.hold_ms * 0.001f * config_.sample_rate);
  reset();
}

void ProgramMixer::set_music_muted(bool muted) noexcept {
  muted_ = muted;
  if (muted_) music_envelope_ = 0.0f;  // Immediate silence override.
}
void ProgramMixer::set_music_gain(float gain) noexcept {
  config_.music_gain = bounded(gain, 0.0f, 1.0f, 0.0f);
}
void ProgramMixer::reset() noexcept {
  music_envelope_ = 0.0f;
  remaining_hold_ = 0;
}

MixerState ProgramMixer::process(const float* mic, const float* music,
                                 float* output, std::size_t count) noexcept {
  if (!output || count == 0) return {};
  double square_sum = 0.0;
  if (mic) {
    for (std::size_t i = 0; i < count; ++i) {
      const float value = sample(mic[i]);
      square_sum += static_cast<double>(value) * value;
    }
  }
  const float rms = static_cast<float>(std::sqrt(square_sum / static_cast<double>(count)));
  const bool above_threshold = rms >= config_.vad_rms;
  if (above_threshold) remaining_hold_ = hold_samples_;
  bool speech = above_threshold || remaining_hold_ > 0;
  for (std::size_t i = 0; i < count; ++i) {
    const bool duck = above_threshold || remaining_hold_ > 0;
    if (!above_threshold && remaining_hold_ > 0) --remaining_hold_;
    const float target = muted_ ? 0.0f :
        config_.music_gain * (duck ? config_.duck_gain : 1.0f);
    if (muted_) {
      music_envelope_ = 0.0f;
    } else {
      const float alpha = target < music_envelope_ ? attack_ : release_;
      music_envelope_ += alpha * (target - music_envelope_);
    }
    const float voice = mic ? sample(mic[i]) * config_.mic_gain : 0.0f;
    const float background = music ? sample(music[i]) * music_envelope_ : 0.0f;
    // Preserve headroom for voice. This is only a final peak clamp, not a
    // professional look-ahead limiter; evaluate a proper limiter in P03.
    const float limited_voice = std::clamp(voice, -config_.output_ceiling, config_.output_ceiling);
    const float low = -config_.output_ceiling - limited_voice;
    const float high = config_.output_ceiling - limited_voice;
    output[i] = limited_voice + std::clamp(background, low, high);
  }
  return {rms, music_envelope_, speech};
}
}  // namespace tes
