// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:io';

import '../media/lan_audio_spike.dart';

/// Only constructed with --dart-define=TES_ENABLE_LAN_SPIKE=true.
/// Not a production session screen and not reachable by default.
class LanSpikeScreen extends StatefulWidget {
  const LanSpikeScreen({super.key});

  @override
  State<LanSpikeScreen> createState() => _LanSpikeScreenState();
}

class _LanSpikeScreenState extends State<LanSpikeScreen> {
  final _address = TextEditingController();
  final _invitation = TextEditingController();
  LanAudioHost? _host;
  LanAudioGuest? _guest;
  bool _busy = false;
  bool _muted = false;
  String _status = 'Idle';

  void _report(String status) {
    if (mounted) setState(() => _status = status);
  }

  Future<void> _startHost() async {
    if (_busy) return;
    final address = InternetAddress.tryParse(_address.text.trim());
    if (address == null) {
      _report('Enter the guide device private IPv4 address');
      return;
    }
    setState(() => _busy = true);
    try {
      final host = await LanAudioHost.start(address, onStatus: _report);
      if (!mounted) {
        await host.close();
        return;
      }
      setState(() {
        _host = host;
        _muted = false;
      });
    } on Object {
      _report('Could not start host. Check permission, address and network.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final guest = await LanAudioGuest.join(_invitation.text, onStatus: _report);
      if (!mounted) {
        await guest.close();
        return;
      }
      setState(() => _guest = guest);
    } on Object {
      _report('Join failed. Check the private invitation and network.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _host?.close();
      await _guest?.close();
    } finally {
      if (mounted) {
        setState(() {
          _host = null;
          _guest = null;
          _busy = false;
          _muted = false;
          _status = 'Stopped';
        });
      }
    }
  }

  @override
  void dispose() {
    final host = _host;
    final guest = _guest;
    if (host != null) unawaited(host.close());
    if (guest != null) unawaited(guest.close());
    _address.dispose();
    _invitation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _host != null || _guest != null;
    return Scaffold(
      appBar: AppBar(title: const Text('LAN audio feasibility test')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text('Trusted test Wi-Fi only. No real traveler data.'),
          const SizedBox(height: 12),
          Text(_status),
          if (!active) ...[
            TextField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Guide private IPv4'),
            ),
            FilledButton(
              onPressed: _busy ? null : _startHost,
              child: const Text('Start test microphone'),
            ),
            TextField(
              controller: _invitation,
              decoration: const InputDecoration(labelText: 'Local invite URL'),
            ),
            FilledButton(
              onPressed: _busy ? null : _join,
              child: const Text('Join as test listener'),
            ),
          ],
          if (_host != null) ...[
            const Text('Share this invitation privately:'),
            SelectableText(_host!.invite),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _muted = !_muted);
                      _host?.setMuted(_muted);
                    },
              child: Text(_muted ? 'Unmute' : 'Mute'),
            ),
          ],
          if (active)
            OutlinedButton(
              onPressed: _busy ? null : _stop,
              child: const Text('Stop test'),
            ),
        ],
      ),
    );
  }
}
