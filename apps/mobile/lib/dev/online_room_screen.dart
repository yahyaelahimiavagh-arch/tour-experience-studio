import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../online/online_contract.dart';
import '../online/online_session.dart';
import '../online/online_webrtc.dart';
import 'audio_diagnostics_panel.dart';

/// Development-only explicit online entry, never automatically selected from
/// local Wi-Fi mode. No bundled server URL, TURN credential or provisioning key.
class OnlineRoomScreen extends StatefulWidget {
  const OnlineRoomScreen({super.key});
  @override
  State<OnlineRoomScreen> createState() => _OnlineRoomScreenState();
}
class _OnlineRoomScreenState extends State<OnlineRoomScreen> with WidgetsBindingObserver {
  final _origin = TextEditingController(), _provision = TextEditingController(), _invite = TextEditingController();
  final _stun = TextEditingController(), _turn = TextEditingController(),
      _turnUser = TextEditingController(), _turnSecret = TextEditingController();
  OnlineDirectorSession? _director;
  OnlineGuestSession? _guest;
  bool _busy = false, _foreground = true, _disposed = false;
  int _generation = 0;
  String? _error;
  OnlineIceConfig _ice() => OnlineIceConfig(stun: _stun.text, turn: _turn.text,
    username: _turnUser.text, credential: _turnSecret.text);

  @override
  void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); }
  void _changed() { if (mounted && !_disposed) setState(() {}); }
  Future<void> _start({required bool director}) async {
    if (_busy || !_foreground) return;
    final gen = ++_generation;
    bool stillAllowed() => mounted && _foreground && gen == _generation;
    setState(() { _busy = true; _error = null; });
    try {
      final ice = _ice();
      if (director) {
        final origin = onlineOrigin(_origin.text);
        final provision = _provision.text.trim();
        _provision.clear();
        final result = await startOnlineDirector(origin, provision, ice, _changed, stillAllowed: stillAllowed);
        if (!mounted || !_foreground || gen != _generation) { await result.close(); return; }
        _director = result;
      } else {
        final invitation = OnlineInvitation.parse(_invite.text);
        final result = await startOnlineGuest(invitation, ice, _changed, stillAllowed: stillAllowed);
        if (!mounted || !_foreground || gen != _generation) { await result.close(); return; }
        _guest = result;
      }
      _turnSecret.clear();
      _turnUser.clear();
    } catch (_) {
      if (stillAllowed()) setState(() => _error = 'Connection unavailable. Check HTTPS, room invite and ICE settings.');
    } finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _stop() async {
    ++_generation;
    final director = _director, guest = _guest;
    _director = null; _guest = null;
    _changed();
    try { await director?.close(); } finally { await guest?.close(); }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      // A native permission dialog can temporarily interrupt startup.
      // Never revive a pending online capture after interruption.
      unawaited(_stop());
    }
  }
  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    final director = _director, guest = _guest;
    if (director != null) unawaited(director.close());
    if (guest != null) unawaited(guest.close());
    for (final controller in [_origin, _provision, _invite, _stun, _turn, _turnUser, _turnSecret]) {
      controller.dispose();
    }
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final director = _director, guest = _guest;
    return Scaffold(appBar: AppBar(title: const Text('Online voice room · development')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Separate online voice trial. Requires your own explicitly configured HTTPS signaling service. No online service is bundled. Video, soundtracks and coordination are not connected to this mode yet.'),
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
        if (director == null && guest == null) ...[
          TextField(controller: _origin, enabled: !_busy,
            decoration: const InputDecoration(labelText: 'HTTPS signaling origin')),
          TextField(controller: _provision, enabled: !_busy, obscureText: true, enableSuggestions: false,
            autocorrect: false, decoration: const InputDecoration(labelText: 'Operator provisioning token')),
          FilledButton(onPressed: _busy ? null : () => unawaited(_start(director: true)),
            child: const Text('Create online room & start microphone')),
          const Divider(),
          TextField(controller: _invite, enabled: !_busy, decoration: const InputDecoration(labelText: 'Online guest invitation')),
          FilledButton(onPressed: _busy ? null : () => unawaited(_start(director: false)),
            child: const Text('Join online as listener')),
          const Divider(),
          const Text('Optional operator ICE configuration (not included in invitation). No server selected automatically.'),
          TextField(controller: _stun, enabled: !_busy, decoration: const InputDecoration(labelText: 'STUN URL')),
          TextField(controller: _turn, enabled: !_busy, decoration: const InputDecoration(labelText: 'TURN URL')),
          TextField(controller: _turnUser, enabled: !_busy, decoration: const InputDecoration(labelText: 'TURN username')),
          TextField(controller: _turnSecret, enabled: !_busy, obscureText: true, enableSuggestions: false,
            autocorrect: false, decoration: const InputDecoration(labelText: 'TURN password')),
        ],
        if (director != null) ...[
          Text(director.closed ? 'Online room stopped. Create a new room to reconnect.' : 'Online voice room active'),
          if (!director.closed) ...[
            if (!director.locked) ...[
              Center(child: ColoredBox(color: Colors.white, child: QrImageView(data: director.invitation, size: 180))),
              SelectableText(director.invitation),
            ],
            Text('Members: ${director.members.length} / 5 (trial limit)'),
            for (final entry in director.members.asMap().entries)
              ListTile(title: Text('Guest ${entry.key + 1}'), subtitle: Text(entry.value.stage.name),
                trailing: IconButton(tooltip: 'Remove guest', icon: const Icon(Icons.person_remove_outlined),
                  onPressed: () => unawaited(director.drop(entry.value.id)))),
            FilledButton(onPressed: () => unawaited(director.changeMute(!director.muted)),
              child: Text(director.muted ? 'Unmute guide' : 'Mute guide')),
            OutlinedButton(onPressed: () => unawaited(director.locked ? director.rotateInvitation() : director.lockInvitation()),
              child: Text(director.locked ? 'Rotate and reopen invitation' : 'Lock invitation')),
          ],
          OutlinedButton(onPressed: () => unawaited(_stop()), child: const Text('End room')),
        ],
        if (guest != null) ...[
          Text(guest.closed ? 'Connection ended. Rejoin using a fresh membership.' :
            guest.active ? 'Audio authorized — actual playback not yet verified.' :
            'Negotiating: ${guest.stage?.name ?? 'waiting'}'),
          if (!guest.closed)
            OutlinedButton(onPressed: () => guest.muteLocal(!guest.locallyMuted),
              child: Text(guest.locallyMuted ? 'Resume listening' : 'Mute listening')),
          if (!guest.closed && guest.media is WebRtcOnlineGuestMedia)
            AudioDiagnosticsPanel(key: ObjectKey(guest), read: (guest.media as WebRtcOnlineGuestMedia).readAudioStats),
          OutlinedButton(onPressed: () => unawaited(_stop()), child: const Text('Leave room')),
        ],
        if (_busy) const LinearProgressIndicator(),
      ]));
  }
}
