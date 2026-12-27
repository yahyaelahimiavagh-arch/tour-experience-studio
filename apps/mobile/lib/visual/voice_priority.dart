/// Conservative source-level thresholds, not calibrated quality guarantees.
/// Never automatically increase bandwidth or restart revoked capture.
enum VisualQuality { standard, reduced, voiceOnly }
enum VoiceHealth { healthy, degraded, severe, unknown }

extension VisualQualityLimits on VisualQuality {
  int get bitrate => switch (this) {
    VisualQuality.standard => 250000,
    VisualQuality.reduced => 90000,
    VisualQuality.voiceOnly => 0,
  };
}

/// Read only audio remote-inbound RTP metrics from the director's audio-only
/// peers. Missing/invalid metrics are unknown, not proof of good audio.
VoiceHealth classifyVoiceMetrics(Iterable<Map<dynamic, dynamic>> reports) {
  var worst = VoiceHealth.unknown;
  for (final values in reports) {
    final loss = values['fractionLost'], rtt = values['roundTripTime'];
    final validLoss = loss is num && loss.isFinite && loss >= 0 && loss <= 1;
    final validRtt = rtt is num && rtt.isFinite && rtt >= 0;
    if (!validLoss && !validRtt) continue;
    if ((validLoss && loss >= .15) || (validRtt && rtt >= .6)) return VoiceHealth.severe;
    if ((validLoss && loss >= .05) || (validRtt && rtt >= .25)) {
      worst = VoiceHealth.degraded;
    } else if (validLoss && validRtt && worst == VoiceHealth.unknown) {
      worst = VoiceHealth.healthy;
    }
  }
  return worst;
}

/// One sample per polling interval; worst connected guest determines policy.
/// Two degraded or unknown samples lower the budget; two more suspend optional visual.
/// Three unknown samples suspend rather than pretending audio is healthy.
/// Severe conditions suspend immediately. Manual reset is local only.
class VoicePriority {
  VisualQuality quality = VisualQuality.standard;
  int _unsafe = 0, _unknown = 0;
  bool observe(Iterable<VoiceHealth> health) {
    final samples = health.toList(growable: false);
    if (samples.isEmpty || quality == VisualQuality.voiceOnly) return false;
    final previous = quality;
    if (samples.contains(VoiceHealth.severe)) {
      quality = VisualQuality.voiceOnly;
    } else if (samples.contains(VoiceHealth.degraded) || samples.contains(VoiceHealth.unknown)) {
      _unsafe++;
      if (samples.contains(VoiceHealth.unknown)) {
        _unknown++;
      } else { _unknown = 0; }
      if (_unknown >= 3) {
        quality = VisualQuality.voiceOnly;
      } else if (_unsafe >= 2) {
        quality = quality == VisualQuality.standard ? VisualQuality.reduced : VisualQuality.voiceOnly;
        _unsafe = 0;
      }
    } else {
      _unsafe = 0;
      _unknown = 0;
    }
    return previous != quality;
  }

  void reset() {
    quality = VisualQuality.standard;
    _unsafe = 0;
    _unknown = 0;
  }
}
