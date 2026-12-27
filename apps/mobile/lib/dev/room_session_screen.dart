// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:io';

import 'package:qr_flutter/qr_flutter.dart';

import '../media/lan_signaling.dart';
import '../session/webrtc_room.dart';

/// Explicit opt-in test UI. It is not a production authentication boundary.
class RoomSessionScreen extends StatefulWidget {
  const RoomSessionScreen({super.key});
  @override
  State<RoomSessionScreen> createState() => _RoomSessionScreenState();
}

class _RoomSessionScreenState extends State<RoomSessionScreen> {
  final _address = TextEditingController();
  final _invitation = TextEditingController();
  LanRoomHost? _host;
  LanRoomGuest? _guest;
  bool _busy = false;
  String? _message;
  List<String> _interfaces = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_findInterfaces());
  }

  Future<void> _findInterfaces() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final addresses = interfaces.expand((interface) => interface.addresses)
          .where((address) => isLanIpv4(address)).map((address) => address.address)
          .toSet().toList();
      if (!mounted) return;
      setState(() {
        _interfaces = addresses;
        if (addresses.length == 1 && _address.text.isEmpty) _address.text = addresses.single;
      });
    } on Object { /* Manual private address remains available. */ }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    if (_busy) return;
    final address = InternetAddress.tryParse(_address.text.trim());
    if (address == null || !isLanIpv4(address)) {
      setState(() => _message = 'Select or enter the guide phone private IPv4 address.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      final host = await LanRoomHost.start(address, onChange: _changed);
      if (!mounted) { await host.close(); return; }
      setState(() => _host = host);
    } on Object {
      if (mounted) setState(() => _message = 'Start failed. Check microphone permission and local network.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join({bool reconnect = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      if (reconnect) {
        final previous = _guest;
        _guest = null;
        await previous?.close();
      }
      final guest = await LanRoomGuest.join(_invitation.text, onChange: _changed);
      if (!mounted) { await guest.close(); return; }
      setState(() => _guest = guest);
    } on Object {
      if (mounted) setState(() => _message = 'Join failed. Check invitation, room capacity and Wi-Fi.');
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
        setState(() { _host = null; _guest = null; _busy = false; _message = 'Session stopped.'; });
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
    final host = _host;
    final guest = _guest;
    return Scaffold(
      appBar: AppBar(title: const Text('Local tour room')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Development mode — trusted test Wi-Fi only. Not for real travelers.'),
          if (_message != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_message!),
          ),
          if (host == null && guest == null) ...[
            const SizedBox(height: 16),
            TextField(controller: _address,
              decoration: const InputDecoration(labelText: 'Guide private IPv4')),
            if (_interfaces.isNotEmpty)
              Wrap(spacing: 6, children: [
                for (final address in _interfaces)
                  ActionChip(label: Text(address), onPressed: _busy ? null : () {
                    _address.text = address;
                  }),
              ]),
            FilledButton(onPressed: _busy ? null : _start,
              child: const Text('Start guide microphone')),
            const Divider(height: 32),
            TextField(controller: _invitation,
              decoration: const InputDecoration(labelText: 'Paste room invitation')),
            FilledButton(onPressed: _busy ? null : () => _join(),
              child: const Text('Join as guest')),
          ],
          if (host != null) ...[
            const SizedBox(height: 16),
            Text('Invite guests', style: Theme.of(context).textTheme.titleLarge),
            Center(child: Container(color: Colors.white, padding: const EdgeInsets.all(8),
              child: QrImageView(data: host.invitation, size: 190.0))),
            const Text('Share the invitation only with intended guests. Camera scanning is not enabled yet.'),
            SelectableText(host.invitation),
            Text('Members: ${host.guests.length} / 5'),
            for (final member in host.guests)
              ListTile(contentPadding: EdgeInsets.zero,
                title: Text('Guest ${member.number}'),
                subtitle: Text(member.connection.name)),
            FilledButton(onPressed: _busy ? null : () {
              host.setMuted(!host.muted); _changed();
            }, child: Text(host.muted ? 'Unmute microphone' : 'Mute microphone')),
          ],
          if (guest != null) ...[
            const SizedBox(height: 16),
            Text('Connection: ${guest.connection.name}'),
            Text(guest.receivedTrack ? 'Remote track received — audible output unverified.'
                : 'Waiting for guide audio track.'),
            if (guest.statusUnavailable) const Text('Room status unavailable. Rejoin if needed.'),
            if (guest.remote != null)
              Text(guest.remote!.hostMuted ? 'Guide microphone muted' : 'Guide microphone enabled'),
            FilledButton(onPressed: _busy ? null : () => guest.setMuted(!guest.muted),
              child: Text(guest.muted ? 'Resume local listening' : 'Mute local listening')),
            OutlinedButton(onPressed: _busy ? null : () => _join(reconnect: true),
              child: const Text('Reconnect (new membership)')),
          ],
          if (host != null || guest != null)
            OutlinedButton(onPressed: _busy ? null : _stop,
              child: Text(host != null ? 'End room' : 'Leave room')),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}
