import 'dart:typed_data';

enum RoomAudioMode { rtcAudio, pcmProgram }

/// One 10 ms, mono 48 kHz signed PCM16 LE block. Data channel carries exactly
/// fixed-size binary packets (no metadata, text, guest recording or files).
const pcmSamples = 480;
const pcmBytes = pcmSamples * 2;
const pcmHeaderBytes = 8;
const pcmPacketBytes = pcmHeaderBytes + pcmBytes;
const pcmChannelLabel = 'tes-program-pcm-v1';
const _magic = 0x54455331; // TES1

class PcmPacket {
  const PcmPacket(this.sequence, this.pcm);
  final int sequence;
  final Uint8List pcm;

  Uint8List encode() {
    if (sequence < 0 || sequence > 0xffffffff || pcm.length != pcmBytes) {
      throw const FormatException('Invalid PCM block');
    }
    final bytes = Uint8List(pcmPacketBytes);
    ByteData.sublistView(bytes).setUint32(0, _magic);
    ByteData.sublistView(bytes).setUint32(4, sequence);
    bytes.setRange(pcmHeaderBytes, bytes.length, pcm);
    return bytes;
  }

  static PcmPacket decode(Uint8List bytes) {
    if (bytes.length != pcmPacketBytes || ByteData.sublistView(bytes).getUint32(0) != _magic) {
      throw const FormatException('Invalid program packet');
    }
    return PcmPacket(ByteData.sublistView(bytes).getUint32(4),
      Uint8List.sublistView(bytes, pcmHeaderBytes));
  }
}

/// Unordered, zero retransmit low-latency candidate. Late frames are discarded
/// rather than accumulated/replayed. Wrap at 2^32 is permitted.
class PcmSequenceGate {
  int? _last;
  bool accept(int sequence) {
    if (sequence < 0 || sequence > 0xffffffff) return false;
    final last = _last;
    if (last != null) {
      final delta = (sequence - last) & 0xffffffff;
      if (delta == 0 || delta >= 0x80000000) return false;
    }
    _last = sequence;
    return true;
  }
}

/// Explicit separate peer: exactly one application m-line, DTLS/SCTP only.
/// No tracks (including inactive audio/video), no other application protocol.
void requirePcmDataSdp(String sdp) {
  if (sdp.length > 90 * 1024) throw const FormatException('SDP too large');
  final lines = sdp.split(RegExp(r'\r?\n')).map((s) => s.trim()).toList();
  final media = lines.where((s) => s.startsWith('m=')).toList();
  if (media.length != 1) throw const FormatException('One data channel media section required');
  final fields = media.single.substring(2).split(RegExp(r'\s+'));
  final port = fields.length == 4 ? int.tryParse(fields[1]) : null;
  if (fields.length != 4 || fields[0] != 'application' || port == null || port <= 0 || port > 65535 ||
      fields[2] != 'UDP/DTLS/SCTP' || fields[3] != 'webrtc-datachannel') {
    throw const FormatException('Expected DTLS/SCTP only');
  }
  final fingerprint = RegExp(r'^a=fingerprint:sha-256 (?:[0-9a-fA-F]{2}:){31}[0-9a-fA-F]{2}$');
  final fp = lines.where((s) => s.startsWith('a=fingerprint:')).toList();
  final sctp = lines.where((s) => s.startsWith('a=sctp-port:')).toList();
  if (fp.length != 1 || !fingerprint.hasMatch(fp.single) || sctp.length != 1) {
    throw const FormatException('Expected encrypted SCTP description');
  }
  final sctpPort = int.tryParse(sctp.single.substring('a=sctp-port:'.length));
  if (sctpPort == null || sctpPort < 1 || sctpPort > 65535) throw const FormatException('Invalid SCTP port');
}
