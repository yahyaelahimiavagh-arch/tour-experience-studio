// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Only a caller-provided, intentionally captured/approved video stream.
class VideoPanel extends StatefulWidget {
  const VideoPanel({super.key, required this.stream});
  final MediaStream stream;
  @override
  State<VideoPanel> createState() => _VideoPanelState();
}

class _VideoPanelState extends State<VideoPanel> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _ready = false, _failed = false;
  bool _disposed = false;

  @override
  void initState() { super.initState(); _initialize(); }
  Future<void> _initialize() async {
    try {
      await _renderer.initialize();
      if (_disposed) { await _renderer.dispose(); return; }
      _renderer.srcObject = widget.stream;
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }
  @override
  void didUpdateWidget(VideoPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && oldWidget.stream != widget.stream) _renderer.srcObject = widget.stream;
  }
  @override
  void dispose() {
    _disposed = true;
    if (_ready) {
      _renderer.srcObject = null;
      _renderer.dispose();
    }
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => AspectRatio(aspectRatio: 16 / 9,
    child: ColoredBox(color: Colors.black, child: _ready
      ? RTCVideoView(_renderer)
      : Center(child: Text(_failed ? 'Video renderer unavailable' : 'Preparing video',
          style: const TextStyle(color: Colors.white)))));
}
