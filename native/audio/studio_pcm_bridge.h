#pragma once

#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// A stable C boundary for a future platform-injected audio source. This is not
// itself a WebRTC AudioDeviceModule or capture hook. All calls for one handle
// must be serialized at the media callback boundary.
// Initial profile: 48 kHz mono, 480 signed PCM16 samples (10 ms) per callback.
typedef struct tes_studio tes_studio;

typedef struct {
  float mic_gain;
  float soundtrack_gain;
  float deck_a_gain;
  float deck_b_gain;
  float duck_gain;
  int ducking;
  int mic_muted;
  int soundtrack_muted;
} tes_studio_controls;

typedef struct {
  float voice_rms;
  float output_peak;
  float duck_envelope;
  float applied_music_gain;
  float deck_b_weight;
  float protection_gain;
  int speech_active;
  uint64_t processed_frames;
} tes_studio_meters;

tes_studio* tes_studio_create(void);
void tes_studio_destroy(tes_studio* handle);
void tes_studio_set_controls(tes_studio* handle, const tes_studio_controls* controls);
void tes_studio_crossfade(tes_studio* handle, float deck_b_weight, float duration_ms);
void tes_studio_reset(tes_studio* handle);

// Null input is silence. Output must have exactly 480 writable samples.
// Returns 0 on success, -1 on invalid handle/output. No allocations per frame.
int tes_studio_process_10ms(tes_studio* handle, const int16_t* mic,
    const int16_t* deck_a, const int16_t* deck_b, int16_t* output,
    tes_studio_meters* meters);

#ifdef __cplusplus
}
#endif
