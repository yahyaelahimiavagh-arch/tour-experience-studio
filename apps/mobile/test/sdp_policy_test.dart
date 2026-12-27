import 'package:flutter_test/flutter_test.dart';
import 'package:tour_experience_studio/session/sdp_policy.dart';

void main() {
  test('only one active receive-only audio media section is permitted', () {
    expect(() => requireReceiveOnlyAudioAnswer('v=0\nm=audio 9 UDP/TLS/RTP/SAVPF 111\na=recvonly'), returnsNormally);
    for (final direction in ['sendonly', 'sendrecv', 'inactive']) {
      expect(() => requireReceiveOnlyAudioAnswer('v=0\nm=audio 9 UDP/TLS/RTP/SAVPF 111\na=$direction'),
          throwsFormatException);
    }
    expect(() => requireReceiveOnlyAudioAnswer('v=0\nm=audio 9 UDP/TLS/RTP/SAVPF 111'), throwsFormatException);
    expect(() => requireReceiveOnlyAudioAnswer('v=0\nm=audio 9 UDP/TLS/RTP/SAVPF 111\na=recvonly\nm=video 9 UDP/TLS/RTP/SAVPF 96\na=recvonly'),
        throwsFormatException);
    expect(() => requireReceiveOnlyAudioAnswer('v=0\nm=audio 9 UDP/TLS/RTP/SAVPF 111\na=recvonly\nm=audio 9 UDP/TLS/RTP/SAVPF 111\na=recvonly'),
        throwsFormatException);
  });
}
