import 'package:flutter/services.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../pilot/audio_diagnostics.dart';

/// Explicit/passive receiver statistics; no recording, file or network
/// export. Only numeric fields are copied upon user action.
class AudioDiagnosticsPanel extends StatefulWidget {
  const AudioDiagnosticsPanel({super.key, required this.read});
  final Future<AudioRtpSnapshot?> Function() read;
  @override
  State<AudioDiagnosticsPanel> createState() => _AudioDiagnosticsPanelState();
}
class _AudioDiagnosticsPanelState extends State<AudioDiagnosticsPanel> with WidgetsBindingObserver {
  late final AudioDiagnosticsSampler _sampler;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sampler = AudioDiagnosticsSampler(read: () => widget.read(),
      onChange: () { if (mounted) setState(() {}); });
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _sampler.stop();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sampler.dispose();
    super.dispose();
  }
  String _value(double? value, String unit) => value == null ? 'Unavailable' : '${value.toStringAsFixed(1)} $unit';
  Future<void> _copy() async {
    final window = _sampler.window;
    // Derived receiver network metrics only. No raw reports or identifiers.
    await Clipboard.setData(ClipboardData(text: [
      'TES receiver network diagnostics; not end-to-end latency',
      'Samples: ${window.samples}; missing: ${window.missing}',
      'Last RTP rate: ${_value(window.last?.rtpKbps, "kbps")}',
      'Last interval loss: ${_value(window.last?.lossPercent, "%")}',
      'Jitter p95: ${_value(window.jitterP95, "ms")}',
      'Selected ICE pair RTT p95: ${_value(window.rttP95, "ms")}',
    ].join('\n')));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Numeric diagnostics copied')));
  }
  @override
  Widget build(BuildContext context) {
    final w = _sampler.window;
    return Card(child: Padding(padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Receiver diagnostics', style: Theme.of(context).textTheme.titleMedium),
        const Text('Local numeric WebRTC stats only. RTT and jitter are not mouth-to-ear delay. No microphone or audio recording.'),
        if (_sampler.running || w.intervals.isNotEmpty) ...[
          Text('Valid: ${w.samples} · missing: ${w.missing} / last 30 intervals'),
          Text('RTP receive rate: ${_value(w.last?.rtpKbps, "kbps")}'),
          Text('Interval packet loss: ${_value(w.last?.lossPercent, "%")}'),
          Text('Jitter p95: ${_value(w.jitterP95, "ms")}'),
          Text('Selected pair RTT p95: ${_value(w.rttP95, "ms")}'),
        ],
        OutlinedButton(onPressed: _sampler.running ? _sampler.stop : () => _sampler.start(),
          child: Text(_sampler.running ? 'Stop diagnostics' : 'Start diagnostics')),
        if (w.intervals.isNotEmpty) TextButton(onPressed: _copy, child: const Text('Copy numeric summary')),
      ])));
  }
}
