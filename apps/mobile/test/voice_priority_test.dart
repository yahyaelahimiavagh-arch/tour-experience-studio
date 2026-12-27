import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/visual/voice_priority.dart';

void main() {
  test('audio telemetry: thresholds, malformed and missing samples', () {
    expect(classifyVoiceMetrics([]), VoiceHealth.unknown);
    expect(classifyVoiceMetrics([{'fractionLost': -1, 'roundTripTime': double.nan}]), VoiceHealth.unknown);
    expect(classifyVoiceMetrics([{'fractionLost': .01, 'roundTripTime': .10}]), VoiceHealth.healthy);
    expect(classifyVoiceMetrics([{'fractionLost': .06, 'roundTripTime': .10}]), VoiceHealth.degraded);
    expect(classifyVoiceMetrics([{'roundTripTime': .8}]), VoiceHealth.severe);
    expect(classifyVoiceMetrics([{'fractionLost': .2}, {'fractionLost': 0, 'roundTripTime': .01}]), VoiceHealth.severe);
    expect(classifyVoiceMetrics([{'fractionLost': .01}]), VoiceHealth.unknown);
  });

  test('worst guest lowers budget, recovery cannot automatically upgrade', () {
    final policy = VoicePriority();
    expect(policy.observe([VoiceHealth.healthy, VoiceHealth.degraded]), false);
    expect(policy.observe([VoiceHealth.degraded]), true);
    expect(policy.quality, VisualQuality.reduced);
    expect(policy.quality.bitrate, 90000);
    expect(policy.observe([VoiceHealth.healthy]), false);
    expect(policy.quality, VisualQuality.reduced);
    policy.observe([VoiceHealth.degraded]);
    expect(policy.observe([VoiceHealth.degraded]), true);
    expect(policy.quality, VisualQuality.voiceOnly);
    expect(policy.observe([VoiceHealth.healthy]), false);
    policy.reset();
    expect(policy.quality, VisualQuality.standard);
  });

  test('severe, unknown and no guests are distinct', () {
    final policy = VoicePriority();
    for (var i = 0; i < 4; i++) {
      expect(policy.observe([]), false);
    }
    policy.observe([VoiceHealth.unknown]);
    policy.observe([VoiceHealth.healthy, VoiceHealth.unknown]);
    expect(policy.observe([VoiceHealth.unknown]), true);
    expect(policy.quality, VisualQuality.voiceOnly);
    policy.reset();
    expect(policy.observe([VoiceHealth.severe]), true);
  });
}
