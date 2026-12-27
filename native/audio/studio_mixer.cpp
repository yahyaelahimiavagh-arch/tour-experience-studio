#include "studio_mixer.h"

#include <algorithm>
#include <cmath>

namespace tes {
namespace {
float bounded(float value, float low, float high, float fallback) noexcept {
  return std::isfinite(value) ? std::clamp(value, low, high) : fallback;
}
float sample(const float* data, std::size_t i) noexcept {
  return data ? bounded(data[i], -1.0f, 1.0f, 0.0f) : 0.0f;
}
float alpha(float ms, float rate) noexcept {
  return ms <= 0.0f ? 1.0f : 1.0f - std::exp(-1.0f / (ms * 0.001f * rate));
}
float smooth(float current, float desired, float coefficient) noexcept {
  return current + coefficient * (desired - current);
}
}  // namespace

StudioMixer::StudioMixer(StudioConfig config) noexcept : config_(config) {
  config_.sample_rate = bounded(config.sample_rate, 8000.0f, 192000.0f, 48000.0f);
  config_.vad_open = bounded(config.vad_open, 0.001f, 1.0f, 0.018f);
  config_.vad_close = bounded(config.vad_close, 0.0001f, config_.vad_open, 0.012f);
  config_.duck_attack_ms = bounded(config.duck_attack_ms, 0.0f, 3000.0f, 35.0f);
  config_.duck_release_ms = bounded(config.duck_release_ms, 0.0f, 10000.0f, 300.0f);
  config_.gain_ramp_ms = bounded(config.gain_ramp_ms, 0.0f, 5000.0f, 30.0f);
  config_.protector_release_ms = bounded(config.protector_release_ms, 0.0f, 5000.0f, 120.0f);
  config_.hold_ms = bounded(config.hold_ms, 0.0f, 5000.0f, 180.0f);
  config_.ceiling = bounded(config.ceiling, 0.1f, 1.0f, 0.95f);
  hold_frames_ = static_cast<std::uint64_t>(config_.hold_ms * 0.001f * config_.sample_rate);
  gain_alpha_ = alpha(config_.gain_ramp_ms, config_.sample_rate);
  duck_attack_ = alpha(config_.duck_attack_ms, config_.sample_rate);
  duck_release_ = alpha(config_.duck_release_ms, config_.sample_rate);
  protector_release_ = alpha(config_.protector_release_ms, config_.sample_rate);
  StudioControls initial;
  initial.mic_gain = config.mic_gain;
  initial.soundtrack_gain = config.soundtrack_gain;
  initial.duck_gain = config.duck_gain;
  set_controls(initial);
  reset();
}

void StudioMixer::set_controls(const StudioControls& controls) noexcept {
  target_ = controls;
  target_.mic_gain = bounded(controls.mic_gain, 0.0f, 2.0f, 0.0f);
  target_.soundtrack_gain = bounded(controls.soundtrack_gain, 0.0f, 1.0f, 0.0f);
  target_.deck_a_gain = bounded(controls.deck_a_gain, 0.0f, 1.0f, 0.0f);
  target_.deck_b_gain = bounded(controls.deck_b_gain, 0.0f, 1.0f, 0.0f);
  target_.duck_gain = bounded(controls.duck_gain, 0.0f, 1.0f, 0.22f);
  if (target_.mic_muted) {
    mic_gain_ = 0.0f;
    detector_open_ = false;
    hold_remaining_ = 0;
  }
  if (target_.soundtrack_muted) music_gain_ = 0.0f;
}

void StudioMixer::crossfade_to(float deck_b_weight, float duration_ms) noexcept {
  fade_target_ = bounded(deck_b_weight, 0.0f, 1.0f, deck_b_weight_);
  const float duration = bounded(duration_ms, 0.0f, 60000.0f, 0.0f);
  fade_remaining_ = static_cast<std::uint64_t>(duration * 0.001f * config_.sample_rate);
  if (fade_remaining_ == 0) {
    deck_b_weight_ = fade_target_;
    fade_step_ = 0.0f;
  } else {
    fade_step_ = (fade_target_ - deck_b_weight_) / static_cast<float>(fade_remaining_);
  }
}

void StudioMixer::reset() noexcept {
  mic_gain_ = 0.0f;
  music_gain_ = 0.0f;
  deck_a_gain_ = 0.0f;
  deck_b_gain_ = 0.0f;
  duck_ = 1.0f;
  protection_ = 1.0f;
  deck_b_weight_ = fade_target_ = fade_step_ = 0.0f;
  fade_remaining_ = hold_remaining_ = processed_ = 0;
  detector_open_ = false;
}

StudioMeters StudioMixer::process(const float* mic, const float* deck_a,
                                  const float* deck_b, float* out,
                                  std::size_t count) noexcept {
  if (!out || count == 0) return {};
  double sum = 0.0;
  if (!target_.mic_muted) {
    for (std::size_t i = 0; i < count; ++i) {
      const double value = sample(mic, i);
      sum += value * value;
    }
  }
  const float rms = static_cast<float>(std::sqrt(sum / static_cast<double>(count)));
  detector_open_ = !target_.mic_muted &&
      (detector_open_ ? rms >= config_.vad_close : rms >= config_.vad_open);
  if (detector_open_) hold_remaining_ = hold_frames_;
  const bool speech_active = detector_open_ || hold_remaining_ > 0;
  float peak = 0.0f;
  for (std::size_t i = 0; i < count; ++i) {
    if (fade_remaining_ > 0) {
      deck_b_weight_ = std::clamp(deck_b_weight_ + fade_step_, 0.0f, 1.0f);
      if (--fade_remaining_ == 0) deck_b_weight_ = fade_target_;
    }
    const bool speech = detector_open_ || hold_remaining_ > 0;
    if (!detector_open_ && hold_remaining_ > 0) --hold_remaining_;
    const float duck_target = target_.ducking && speech ? target_.duck_gain : 1.0f;
    duck_ = smooth(duck_, duck_target, duck_target < duck_ ? duck_attack_ : duck_release_);
    mic_gain_ = target_.mic_muted ? 0.0f : smooth(mic_gain_, target_.mic_gain, gain_alpha_);
    music_gain_ = target_.soundtrack_muted ? 0.0f :
        smooth(music_gain_, target_.soundtrack_gain, gain_alpha_);
    deck_a_gain_ = smooth(deck_a_gain_, target_.deck_a_gain, gain_alpha_);
    deck_b_gain_ = smooth(deck_b_gain_, target_.deck_b_gain, gain_alpha_);

    // Linear gain crossfader has constant total gain for correlated inputs.
    // Voice is given headroom before the combined soundtrack is protected.
    const float voice = std::clamp(sample(mic, i) * mic_gain_, -config_.ceiling, config_.ceiling);
    const float bed = (sample(deck_a, i) * deck_a_gain_ * (1.0f - deck_b_weight_) +
                       sample(deck_b, i) * deck_b_gain_ * deck_b_weight_) *
                      music_gain_ * duck_;
    float allowed = 1.0f;
    if (bed > 0.0f) allowed = std::clamp((config_.ceiling - voice) / bed, 0.0f, 1.0f);
    else if (bed < 0.0f) allowed = std::clamp((-config_.ceiling - voice) / bed, 0.0f, 1.0f);
    // Instantaneous attenuation of music, smooth recovery. This is a
    // voice-priority peak protector, not a lookahead broadcast limiter.
    protection_ = allowed < protection_ ? allowed :
        std::min(allowed, smooth(protection_, allowed, protector_release_));
    out[i] = std::clamp(voice + bed * protection_, -config_.ceiling, config_.ceiling);
    peak = std::max(peak, std::fabs(out[i]));
  }
  processed_ += count;
  return {rms, peak, duck_, music_gain_ * duck_, deck_b_weight_,
          protection_, speech_active, processed_};
}
}  // namespace tes
