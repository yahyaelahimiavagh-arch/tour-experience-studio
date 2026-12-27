#pragma once

#include <cstddef>
#include <cstdint>

namespace tes {

struct StudioConfig {
  float sample_rate = 48000.0f;
  float mic_gain = 1.0f;
  float soundtrack_gain = 0.7f;
  float duck_gain = 0.22f;
  float vad_open = 0.018f;
  float vad_close = 0.012f;
  float duck_attack_ms = 35.0f;
  float duck_release_ms = 300.0f;
  float hold_ms = 180.0f;
  float gain_ramp_ms = 30.0f;
  float protector_release_ms = 120.0f;
  float ceiling = 0.95f;
};

struct StudioControls {
  float mic_gain = 1.0f;
  float soundtrack_gain = 0.7f;
  float deck_a_gain = 1.0f;
  float deck_b_gain = 1.0f;
  float duck_gain = 0.22f;
  bool ducking = true;
  bool mic_muted = false;
  bool soundtrack_muted = false;
};

struct StudioMeters {
  float voice_rms = 0.0f;
  float output_peak = 0.0f;
  float duck_envelope = 1.0f;
  float applied_music_gain = 0.0f;
  float deck_b_weight = 0.0f;
  float protection_gain = 1.0f;
  bool speech_active = false;
  std::uint64_t processed_frames = 0;
};

// Single-thread-owned mono PCM DSP. Configure and process on a serialized
// audio/control boundary. No lock, allocation, I/O or network work in process.
class StudioMixer {
 public:
  explicit StudioMixer(StudioConfig config = {}) noexcept;
  void set_controls(const StudioControls& controls) noexcept;
  // Crossfade from the current deck position; 0 = A, 1 = B.
  void crossfade_to(float deck_b_weight, float duration_ms) noexcept;
  void reset() noexcept;
  StudioMeters process(const float* mic, const float* deck_a,
                       const float* deck_b, float* out, std::size_t count) noexcept;

 private:
  StudioConfig config_;
  StudioControls target_;
  float mic_gain_ = 0.0f;
  float music_gain_ = 0.0f;
  float deck_a_gain_ = 0.0f;
  float deck_b_gain_ = 0.0f;
  float duck_ = 1.0f;
  float protection_ = 1.0f;
  float deck_b_weight_ = 0.0f;
  float fade_target_ = 0.0f;
  float fade_step_ = 0.0f;
  std::uint64_t fade_remaining_ = 0;
  std::uint64_t hold_frames_ = 0;
  std::uint64_t hold_remaining_ = 0;
  std::uint64_t processed_ = 0;
  float gain_alpha_ = 1.0f;
  float duck_attack_ = 1.0f;
  float duck_release_ = 1.0f;
  float protector_release_ = 1.0f;
  bool detector_open_ = false;
};

}  // namespace tes
