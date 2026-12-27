/// Enforce the microphone-only receive direction at the signaling boundary.
/// Not a substitute for send-only WebRTC transceivers and real device testing.
void requireReceiveOnlyAudioAnswer(String sdp) {
  final lines = sdp.split(RegExp(r'\r?\n')).map((line) => line.trim()).toList();
  String? sessionDirection;
  String? mediaDirection;
  String? mediaType;
  bool active = false;
  var activeAudio = 0;
  const directions = {'a=sendrecv', 'a=sendonly', 'a=recvonly', 'a=inactive'};

  void finalizeMedia() {
    if (mediaType == null || !active) return;
    if (mediaType != 'audio') throw const FormatException('Only audio is allowed');
    final direction = mediaDirection ?? sessionDirection ?? 'a=sendrecv';
    if (direction != 'a=recvonly' && direction != 'a=inactive') {
      throw const FormatException('Guest may not publish media');
    }
    if (direction == 'a=recvonly') activeAudio++;
  }

  for (final line in lines) {
    if (line.startsWith('m=')) {
      finalizeMedia();
      final fields = line.substring(2).split(RegExp(r'\s+'));
      if (fields.length < 3) throw const FormatException('Malformed media line');
      final port = int.tryParse(fields[1].split('/').first);
      if (port == null || port < 0 || port > 65535) {
        throw const FormatException('Malformed media port');
      }
      mediaType = fields[0];
      active = port != 0;
      mediaDirection = null;
    } else if (directions.contains(line)) {
      if (mediaType == null) {
        if (sessionDirection != null) throw const FormatException('Duplicate session direction');
        sessionDirection = line;
      } else {
        if (mediaDirection != null) throw const FormatException('Duplicate media direction');
        mediaDirection = line;
      }
    }
  }
  finalizeMedia();
  if (activeAudio != 1) throw const FormatException('Exactly one receive-only audio stream required');
}
