import 'dart:convert';

/// Exactly one video media section, explicit required direction; no audio,
/// data channel, extra/inactive sections or default bidirectional SDP.
void requireVideoSdp(String sdp, {required bool sendOnly}) {
  var sections = 0;
  String? sessionDirection, mediaDirection;
  const directions = {'a=sendrecv', 'a=sendonly', 'a=recvonly', 'a=inactive'};
  for (final raw in sdp.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.startsWith('m=')) {
      sections++;
      final fields = line.substring(2).split(RegExp(r'\s+'));
      final port = fields.length >= 3 ? int.tryParse(fields[1].split('/').first) : null;
      if (sections != 1 || fields.first != 'video' || port == null || port < 1 || port > 65535) {
        throw const FormatException('One active video-only section required');
      }
    } else if (directions.contains(line)) {
      if (sections == 0) {
        if (sessionDirection != null) throw const FormatException('Duplicate session direction');
        sessionDirection = line;
      } else {
        if (mediaDirection != null) throw const FormatException('Duplicate media direction');
        mediaDirection = line;
      }
    }
  }
  if (sections != 1 || (mediaDirection ?? sessionDirection) !=
      (sendOnly ? 'a=sendonly' : 'a=recvonly')) {
    throw const FormatException('Invalid video direction');
  }
}

/// Bound per-peer SDP so two pending answers fit in a camera poll response.
void requireBoundedVideoSdp(String sdp, {required bool sendOnly}) {
  if (utf8.encode(sdp).length > 24 * 1024) throw const FormatException('Video SDP too large');
  requireVideoSdp(sdp, sendOnly: sendOnly);
}
