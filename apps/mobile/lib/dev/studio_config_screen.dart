// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../studio/studio_controller.dart';

/// A clearly labeled configuration preview; no local music playback is passed
/// off as program output. Native media integration is deliberately unbound.
class StudioConfigScreen extends StatefulWidget {
  const StudioConfigScreen({super.key});
  @override
  State<StudioConfigScreen> createState() => _StudioConfigScreenState();
}

class _StudioConfigScreenState extends State<StudioConfigScreen> {
  StudioControls _settings = StudioControls();

  Widget _gain(String title, double value, double maximum,
      ValueChanged<double> change) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(title), Text('${(value * 100).round()}%'),
      ]),
      Slider(value: value, min: 0, max: maximum, onChanged: change),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Live Audio Studio')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Configuration only — outbound program source disconnected.'),
        const SizedBox(height: 18),
        _gain('Guide microphone', _settings.micGain, 2,
            (value) => setState(() => _settings = _settings.copyWith(micGain: value))),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Mute microphone'),
            value: _settings.micMuted,
            onChanged: (value) => setState(() => _settings = _settings.copyWith(micMuted: value))),
        const Divider(),
        _gain('Soundtrack', _settings.soundtrackGain, 1,
            (value) => setState(() => _settings = _settings.copyWith(soundtrackGain: value))),
        FilledButton(
          onPressed: () => setState(() => _settings = _settings.copyWith(
            soundtrackMuted: !_settings.soundtrackMuted,
          )),
          child: Text(_settings.soundtrackMuted ? 'Enable soundtrack preference' : 'Silence soundtrack preference'),
        ),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Voice-priority ducking'),
            value: _settings.ducking,
            onChanged: (value) => setState(() => _settings = _settings.copyWith(ducking: value))),
        _gain('Music level while speaking', _settings.duckGain, 1,
            (value) => setState(() => _settings = _settings.copyWith(duckGain: value))),
        const Divider(),
        _gain('Deck A', _settings.deckAGain, 1,
            (value) => setState(() => _settings = _settings.copyWith(deckAGain: value))),
        _gain('Deck B', _settings.deckBGain, 1,
            (value) => setState(() => _settings = _settings.copyWith(deckBGain: value))),
        Text('Crossfade: ${(_settings.crossfadeMs / 1000).toStringAsFixed(1)} s'),
        Slider(min: 0, max: 10000, divisions: 20, value: _settings.crossfadeMs.toDouble(),
            onChanged: (value) => setState(() => _settings = _settings.copyWith(crossfadeMs: value.round()))),
        const SizedBox(height: 8),
        const Text('Playback and meters remain disabled until the native program source is integrated.'),
      ],
    ),
  );
}
