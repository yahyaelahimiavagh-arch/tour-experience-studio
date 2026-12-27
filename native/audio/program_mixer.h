#pragma once

#include <cstddef>
#include <cstdint>

namespace tes {

// Initial mono float-PCM DSP spike. Not connected to WebRTC capture/injection.
// Intended for a single real-time processing thread; the owner must serialize
// settings updates. No file access, memory allocations or networking in process().
struct MixerConfig {
  float sample_rate = 48000.0f;
  float mic_gain = 1.0f;
  float music_gain = 0.7f;
  float duck_gain = 0.22f;
  float vad_rms = 0.018f;
  float attack_ms = 35.0f;
  float release_ms = 300.0f;
  float hold_ms = 180.0f;
  float output_ceiling = 0.95f;
};

struct MixerState {
  float voice_rms = 0.0f;
  float applied_music_gain = 0.0f;
  bool speech_active = false;
};

class ProgramMixer {
 public:
  explicit ProgramMixer(MixerConfig config = {}) noexcept;
  void set_music_muted(bool muted) noexcept;
  void set_music_gain(float gain) noexcept;
  void reset() noexcept;

  // Input pointers may be null (silence). All provided buffers contain count
  // mono float samples. The destination must be valid for count samples.
  // In-place processing is supported; block RMS is measured before writes.
  MixerState process(const float* mic, const float* music, float* output,
                     std::size_t count) noexcept;

 private:
  MixerConfig config_;
  float music_envelope_ = 0.0f;
  float attack_ = 1.0f;
  float release_ = 1.0f;
  std::uint64_t hold_samples_ = 0;
  std::uint64_t remaining_hold_ = 0;
  bool muted_ = false;
};
}  // namespace tes
