import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';
import 'package:tour_experience_studio/pilot/listener_gate.dart';
import 'package:tour_experience_studio/visual/voice_priority.dart';

void main() {
  test('answer, authenticated host state, connection, foreground and mute are all required', () {
    final gate = ListenerGate();
    gate.connection(ConnectionStatus.connected);
    gate.confirm(answered: true, connection: ConnectionStatus.connected, muted: false);
    expect(gate.listening, false);
    gate.answerAccepted = true;
    expect(gate.listening, true);
    gate.locallyMuted = true;
    expect(gate.listening, false);
    gate.locallyMuted = false;
    gate.foreground = false;
    gate.statusLost();
    gate.foreground = true;
    expect(gate.listening, false);
    gate.confirm(answered: true, connection: ConnectionStatus.connected, muted: true);
    expect(gate.listening, false);
    gate.confirm(answered: true, connection: ConnectionStatus.connected, muted: false);
    expect(gate.listening, true);
    gate.connection(ConnectionStatus.reconnecting);
    gate.connection(ConnectionStatus.connected);
    expect(gate.listening, false);
    gate.confirm(answered: true, connection: ConnectionStatus.connected, muted: false);
    expect(gate.listening, true);
    gate.close();
    gate.confirm(answered: true, connection: ConnectionStatus.connected, muted: false);
    expect(gate.listening, false);
  });

  test('background, explicit stop and disposal invalidate pending starts', () {
    final gate = PilotStartGate();
    final first = gate.begin();
    gate.foreground(false, invalidate: false);
    expect(gate.allows(first), false);
    gate.foreground(true);
    expect(gate.allows(first), true);
    gate.foreground(false);
    gate.foreground(true);
    expect(gate.allows(first), false);
    final second = gate.begin();
    expect(gate.allows(second), true);
    gate.cancel();
    expect(gate.allows(second), false);
    gate.dispose();
    expect(gate.begin, throwsStateError);
  });

  test('alternating degraded and unknown cannot postpone visual downgrade', () {
    final policy = VoicePriority();
    policy.observe([VoiceHealth.degraded]);
    expect(policy.observe([VoiceHealth.unknown]), true);
    expect(policy.quality, VisualQuality.reduced);
    policy.observe([VoiceHealth.degraded]);
    expect(policy.observe([VoiceHealth.unknown]), true);
    expect(policy.quality, VisualQuality.voiceOnly);
  });
}
