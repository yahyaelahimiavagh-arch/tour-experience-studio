import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/domain.dart';

void main() {
  test('Guests cannot issue director or contributor actions', () {
    expect(rolePermits(SessionRole.guest, SessionAction.subscribe), isTrue);
    for (final action in SessionAction.values.where(
      (action) => action != SessionAction.subscribe,
    )) {
      expect(rolePermits(SessionRole.guest, action), isFalse);
    }
  });

  test('Contributor can request camera but cannot select program', () {
    expect(rolePermits(SessionRole.contributor, SessionAction.requestCamera), isTrue);
    expect(rolePermits(SessionRole.contributor, SessionAction.selectProgram), isFalse);
    expect(rolePermits(SessionRole.contributor, SessionAction.controlCue), isFalse);
  });

  test('Director can manage program and session', () {
    expect(rolePermits(SessionRole.director, SessionAction.manageSession), isTrue);
    expect(rolePermits(SessionRole.director, SessionAction.approveSource), isTrue);
  });
}
