import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/pilot/guide_background_audio.dart';

void main() {
  test('temporary background preserves only an active guide with explicit service', () {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden,
        AppLifecycleState.paused, AppLifecycleState.resumed]) {
      expect(preserveGuideRoom(state: state, serviceReady: true, voiceRoomActive: true), isTrue);
      expect(preserveGuideRoom(state: state, serviceReady: false, voiceRoomActive: true), isFalse);
      expect(preserveGuideRoom(state: state, serviceReady: true, voiceRoomActive: false), isFalse);
    }
    expect(preserveGuideRoom(state: AppLifecycleState.detached,
      serviceReady: true, voiceRoomActive: true), isFalse);
  });
}
