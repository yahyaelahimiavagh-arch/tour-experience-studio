// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'package:file_selector/file_selector.dart';

import 'package:qr_flutter/qr_flutter.dart';

import '../domain.dart';
import '../media/lan_signaling.dart';
import '../program/pcm_wire.dart';
import '../program/pcm_health.dart';
import '../session/webrtc_room.dart';
import '../visual/camera_contributor.dart';
import '../visual/visual_room.dart';
import '../visual/voice_priority.dart';
import '../visual/still_import.dart';
import '../visual/still_media.dart';
import 'video_panel.dart';
import 'coordination_panel.dart';
import 'audio_diagnostics_panel.dart';
import '../pilot/listener_gate.dart';
import '../pilot/guide_background_audio.dart';
import '../routes/route_manifest.dart';
import '../routes/route_cue_preflight.dart';
import '../routes/route_workspace.dart';
import 'route_preparation_screen.dart';
import 'live_tour_panel.dart';

/// Explicit opt-in test UI. It is not a production authentication boundary.
class RoomSessionScreen extends StatefulWidget {
  const RoomSessionScreen({super.key, this.enableVisual = false, this.enableCoordination = false,
    this.enableTour = false, this.role});
  final bool enableVisual, enableCoordination, enableTour;
  // Null preserves the original combined developer harness.
  final SessionRole? role;
  @override
  State<RoomSessionScreen> createState() => _RoomSessionScreenState();
}

class _RoomSessionScreenState extends State<RoomSessionScreen> with WidgetsBindingObserver {
  final _address = TextEditingController();
  final _invitation = TextEditingController();
  final _assistantInvite = TextEditingController();
  CameraContributor? _assistant;
  String? _cameraInvitation;
  bool _foreground = true, _closing = false, _disposed = false;
  final _startGate = PilotStartGate();
  final _guideBackground = GuideBackgroundAudio();
  bool _keepGuideAudio = true, _guideBackgroundActive = false;
  bool _allowOpenBrowserJoin = false;
  Completer<void>? _resumeWaiter;
  bool get _canKeepGuideAudio => Platform.isAndroid && widget.enableTour &&
    _directorRole;
  LanRoomHost? _host;
  RouteManifest? _selectedRoute;
  RouteAudioPreflight? _routeCheck;
  RouteWorkspace? _workspace;
  bool get _directorRole => widget.role == null || widget.role == SessionRole.director;
  bool get _guestRole => widget.role == null || widget.role == SessionRole.guest;
  bool get _assistantRole => widget.enableVisual &&
    (widget.role == null || widget.role == SessionRole.contributor);
  bool get _hasSession => _host != null || _guest != null || _assistant != null;
  LanRoomGuest? _guest;
  bool _busy = false;
  bool _pcmTrial = false;
  bool get _pcmOption => widget.enableTour && (_directorRole || _guestRole) &&
    Platform.isAndroid && const bool.fromEnvironment('TES_ENABLE_PCM_PROGRAM');
  RoomAudioMode get _audioMode => _pcmOption && _pcmTrial ? RoomAudioMode.pcmProgram : RoomAudioMode.rtcAudio;
  String? _message;
  List<String> _interfaces = const [];
  Map<String, String> _interfaceNames = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The Android guide's first hotspot pilot defaults to direct PCM/HTTP.
    if (_pcmOption && widget.role == SessionRole.director) _pcmTrial = true;
    // Keep the role-specific pilot entry passive until the guide requests a scan.
    if (widget.role == null && _directorRole) unawaited(_findInterfaces());
  }

  Future<void> _findInterfaces() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final names = <String, String>{
        for (final interface in interfaces)
          for (final address in interface.addresses)
            if (isLanIpv4(address)) address.address: interface.name,
      };
      final addresses = names.keys.toList();
      if (!mounted) return;
      setState(() {
        _interfaces = addresses;
        _interfaceNames = names;
        if (addresses.isNotEmpty && !addresses.contains(_address.text.trim())) {
          // After toggling Wi-Fi/hotspot, a previously selected IP may be stale.
          _address.text = addresses.length == 1 ? addresses.single : '';
        }
      });
    } on Object { /* Manual private address remains available. */ }
  }

  void _changed() {
    if (mounted && !_disposed) setState(() {});
  }

  Future<void> _prepareRoute() async {
    if (!_directorRole || _hasSession || _busy || _closing || !_foreground) return;
    // No live room exists while files are edited/withdrawn.
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => RoutePreparationScreen(workspace: _workspace)));
    if (mounted) setState(() { _selectedRoute = null; _routeCheck = null; });
  }

  Future<void> _chooseRoute() async {
    if (!_directorRole || _hasSession || _busy || _closing || !_foreground) return;
    setState(() { _busy = true; _message = null; });
    try {
      final workspace = _workspace ?? await RouteWorkspace.open();
      final catalog = await workspace.routes.catalog();
      if (!mounted || !_foreground || _disposed) return;
      final routes = catalog.where((entry) => entry.manifest != null).map((entry) => entry.manifest!).toList();
      if (routes.isEmpty) {
        setState(() => _message = 'No saved routes. Prepare a route or start a narration-only room.');
        return;
      }
      final route = await showDialog<RouteManifest>(context: context, builder: (context) => SimpleDialog(
        title: const Text('Pin a saved route revision'),
        children: [for (final route in routes)
          SimpleDialogOption(onPressed: () => Navigator.pop(context, route),
            child: Text('${route.title} · v${route.version}'))],
      ));
      if (mounted && _foreground && route != null) {
        final report = await inspectRouteAudio(route, workspace.audio,
          stillAllowed: () => mounted && _foreground && !_disposed);
        if (!mounted || !_foreground || _disposed) return;
        setState(() { _workspace = workspace; _selectedRoute = route; _routeCheck = report; });
      }
    } catch (_) { if (mounted) setState(() => _message = 'Local route library unavailable.'); }
    finally { if (mounted && !_disposed) setState(() => _busy = false); }
  }

  Future<void> _start() async {
    if (!_directorRole || _hasSession || _busy || _closing || !_foreground) return;
    final address = InternetAddress.tryParse(_address.text.trim());
    if (address == null || !isLanIpv4(address)) {
      setState(() => _message = 'Select or enter the guide phone private IPv4 address.');
      return;
    }
    final generation = _startGate.begin();
    bool allowed() => mounted && !_disposed && _startGate.allows(generation);
    final keepAudio = _canKeepGuideAudio && _keepGuideAudio;
    LanRoomHost? host;
    bool adopted = false, serviceAttempted = false;
    setState(() { _busy = true; _message = null; });
    try {
      // Notification permission is requested before microphone capture;
      // the guide can explicitly retry or disable background audio.
      if (keepAudio && !await _guideBackground.prepare()) {
        if (mounted && !_disposed) setState(() => _message =
          'Allow guide notifications, then tap Start again. You can disable background audio for foreground-only use.');
        return;
      }
      if (!allowed()) return;
      final selection = _selectedRoute, workspace = _workspace;
      final route = selection == null ? null : await workspace!.routes.load(selection.id, selection.version);
      if (!allowed()) return;
      host = await LanRoomHost.start(address, onChange: _changed,
        enableVisual: widget.enableVisual, enableCoordination: widget.enableCoordination,
        allowOpenBrowserJoin: _audioMode == RoomAudioMode.pcmProgram && _allowOpenBrowserJoin,
        route: route, routeAudio: route == null ? null : workspace!.audio, audioMode: _audioMode, stillAllowed: allowed);
      if (!allowed()) return;
      if (keepAudio) {
        serviceAttempted = true;
        await _guideBackground.start(() {
          if (mounted && !_disposed) unawaited(_stop());
        });
        if (!allowed()) return;
      }
      setState(() { _host = host; _guideBackgroundActive = keepAudio; });
      adopted = true;
    } on Object {
      if (allowed()) setState(() => _message = serviceAttempted
        ? 'Background audio could not start. Check guide notifications or disable background audio and retry.'
        : 'Start failed. Check route revision, microphone permission, local network and selected audio mode. If Android requested permission, retry explicitly.');
    } finally {
      if (!adopted) {
        try { await host?.close(); } on Object { /* Unadopted room must be retired. */ }
        if (serviceAttempted) await _guideBackground.stop();
      }
      if (mounted && !_disposed) setState(() => _busy = false);
    }
  }

  Future<void> _join({bool reconnect = false}) async {
    if (!_guestRole || _host != null || _assistant != null || (!reconnect && _guest != null) ||
        _busy || _closing || !_foreground) return;
    final generation = _startGate.begin();
    bool allowed() => mounted && !_disposed && _startGate.allows(generation);
    setState(() { _busy = true; _message = null; });
    try {
      if (reconnect) {
        final previous = _guest;
        _guest = null;
        await previous?.close();
      }
      if (!allowed()) return;
      final guest = await LanRoomGuest.join(_invitation.text, onChange: _changed, audioMode: _audioMode, stillAllowed: allowed);
      if (!allowed()) { await guest.close(); return; }
      guest.coordinationForeground(_foreground);
      setState(() => _guest = guest);
    } on Object {
      if (allowed()) setState(() => _message = 'Join failed. Check invitation, room capacity and Wi-Fi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestCamera() async {
    if (!_assistantRole || _hasSession || _busy || _closing || !_foreground) return;
    final generation = _startGate.begin();
    bool allowed() => mounted && !_disposed && _startGate.allows(generation);
    setState(() { _busy = true; _message = null; });
    try {
      final assistant = await CameraContributor.request(_assistantInvite.text, onChange: _changed);
      if (!allowed()) { await assistant.close(); return; }
      setState(() => _assistant = assistant);
    } catch (_) {
      if (allowed()) setState(() => _message = 'Assistant invitation unavailable.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _visualAction(FutureOr<void> Function() action) async {
    if (_busy || _closing || !_foreground) return;
    setState(() { _busy = true; _message = null; });
    try { await action(); }
    catch (_) { if (mounted) setState(() => _message = 'Video action unavailable. Guide audio is independent.'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _chooseStill(VisualRoom visual) async {
    final allowed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Educational image'),
      content: const Text('Select only a PNG you have permission to share with the group. The app will resize it, discard original metadata and keep only the selected image in memory. Do not select personal documents or traveler photos.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm rights & select')),
      ],
    ));
    if (allowed != true || !mounted) return;
    final selected = await openFile(acceptedTypeGroups: [
      const XTypeGroup(label: 'PNG image', extensions: ['png'], mimeTypes: ['image/png'],
        uniformTypeIdentifiers: ['public.png']),
    ]);
    if (selected == null || !mounted) return;
    if (await selected.length() > maxStillInputBytes) throw const FormatException('Image exceeds input size');
    final image = await normalizeStill(await readBoundedStill(selected.openRead()), rightsConfirmed: true);
    // The Android picker may deliver its result just before Flutter's
    // resumed notification. Apply only to the original live room.
    if (mounted && !_disposed && !_foreground && _host?.visual == visual) {
      final waiter = _resumeWaiter ??= Completer<void>();
      try { await waiter.future.timeout(const Duration(seconds: 3)); }
      on TimeoutException { /* Never publish while in background. */ }
      finally { if (_resumeWaiter == waiter) _resumeWaiter = null; }
    }
    if (!mounted || _disposed || !_foreground || _host?.visual != visual) return;
    visual.selectStill(image);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      final waiter = _resumeWaiter;
      if (waiter != null && !waiter.isCompleted) waiter.complete();
    }
    final background = state == AppLifecycleState.paused || state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    _startGate.foreground(_foreground, invalidate: background);
    final assistant = _assistant;
    if (assistant != null) assistant.setForeground(_foreground, permissionDialogPossible: state == AppLifecycleState.inactive);
    _guest?.coordinationForeground(_foreground);
    _host?.tour?.foreground(_foreground, inactive: state == AppLifecycleState.inactive);
    final keepRoom = preserveGuideRoom(state: state, serviceReady: _guideBackgroundActive,
      voiceRoomActive: _host != null);
    if (background && !keepRoom) {
      // Native guests and guides without an explicit active service remain foreground-only.
      unawaited(_stop(background: true));
    } else if (!_foreground) {
      // Only voice stays live with the notification. No camera, still or
      // location authorization is automatically restored on return.
      final coordination = _host?.coordination;
      if (coordination != null && coordination.locationAllowed) coordination.setLocationAllowed(false);
      final guest = _guest;
      if (guest != null && !guest.closed) { guest.clearStill(); unawaited(guest.stopVideo()); }
      final visual = _host?.visual;
      if (visual != null) unawaited(visual.stopAllVisual());
    }
  }

  Future<void> _stop({bool background = false}) async {
    _startGate.cancel();
    if (_closing) return;
    _closing = true;
    final host = _host, guest = _guest, assistant = _assistant;
    final hadGuideService = _guideBackgroundActive;
    _guideBackgroundActive = false;
    final waiter = _resumeWaiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
    _host = null; _guest = null; _assistant = null; _cameraInvitation = null;
    if (mounted && !_disposed) setState(() => _message = background
      ? 'Session ended on background. Restart explicitly.' : 'Session stopped.');
    // Each closure starts independently, so a slow visual or guest cleanup
    // never delays muting the guide.
    Future<void> safe(Future<void>? operation) async { try { await operation; } catch (_) {} }
    try {
      await Future.wait<void>([safe(host?.close()), safe(guest?.close()), safe(assistant?.close()),
        if (hadGuideService) safe(_guideBackground.stop())]);
    } finally {
      _closing = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _startGate.dispose();
    WidgetsBinding.instance.removeObserver(this);
    final waiter = _resumeWaiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
    if (_guideBackgroundActive) unawaited(_guideBackground.stop());
    _guideBackgroundActive = false;
    final host = _host;
    final guest = _guest;
    final assistant = _assistant;
    if (assistant != null) unawaited(assistant.close());
    if (host != null) unawaited(host.close());
    if (guest != null) unawaited(guest.close());
    _address.dispose();
    _invitation.dispose();
    _assistantInvite.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = _host;
    final guest = _guest;
    final assistant = _assistant;
    final visual = host?.visual;
    final camera = visual?.camera;
    final cameraStream = camera == null ? null : host?.visualMedia?.preview(camera.sourceId);
    final guestStream = guest?.videoStream;
    final assistantStream = assistant?.preview;
    final title = switch (widget.role) {
      SessionRole.director => 'Guide studio',
      SessionRole.guest => 'Listen to tour',
      SessionRole.contributor => 'Assistant camera',
      null => widget.enableTour ? 'Live tour studio' : widget.enableVisual ? 'Visual tour studio' : 'Local tour room',
    };
    return PopScope(
      canPop: !_hasSession && !_busy && !_closing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && mounted && !_disposed && (_hasSession || _busy || _closing)) {
          setState(() => _message = _hasSession
            ? 'End or leave the active session before returning.' : 'Wait for the current operation to end.');
        }
      },
      child: Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Development mode — trusted test Wi-Fi only. Not for real travelers.'),
          if (_message != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_message!),
          ),
          if (host == null && guest == null && assistant == null) ...[
            const SizedBox(height: 16),
            if (_pcmOption)
              SwitchListTile(contentPadding: EdgeInsets.zero,
                title: Text(_directorRole ? 'Offline hotspot (direct browser audio)' : 'Experimental Android PCM program'),
                subtitle: Text(_directorRole
                  ? 'Recommended for phone hotspot without internet. Enable the guide notification to keep live narration while switching apps. Off selects WebRTC.'
                  : 'Native PCM data-channel test receiver. Browser guests do not need this app.'),
                value: _pcmTrial, onChanged: _busy || _closing ? null : (value) => setState(() => _pcmTrial = value)),
            if (_directorRole && _audioMode == RoomAudioMode.pcmProgram)
              SwitchListTile(contentPadding: EdgeInsets.zero,
                title: const Text('Join without PIN'),
                subtitle: const Text('Trusted Wi-Fi only. Anyone on this network with the short address can join. QR invitations work without typing a PIN in either mode.'),
                value: _allowOpenBrowserJoin, onChanged: _busy || _closing ? null
                  : (value) => setState(() => _allowOpenBrowserJoin = value)),
            if (widget.role != null && (_directorRole || _guestRole))
              Text(_audioMode == RoomAudioMode.pcmProgram
                ? 'Offline direct audio · maximum two listeners for this pilot'
                : 'Voice mode · microphone only · no outgoing music'),
            if (_directorRole && widget.enableTour) ...[
              Text('Director route', style: Theme.of(context).textTheme.titleLarge),
              Text(_selectedRoute == null ? 'No route selected · narration-only room'
                : '${_selectedRoute!.title} · v${_selectedRoute!.version} · sharing off by default'),
              if (_routeCheck != null && _selectedRoute != null && _routeCheck!.appliesTo(_selectedRoute!))
                RoutePreflightPanel(report: _routeCheck!, programMode: _audioMode == RoomAudioMode.pcmProgram),
              OutlinedButton(onPressed: _busy || _closing ? null : _chooseRoute,
                child: const Text('Choose saved route')),
              OutlinedButton(onPressed: _busy || _closing ? null : _prepareRoute,
                child: const Text('Prepare or manage routes')),
              if (_selectedRoute != null) TextButton(onPressed: _busy ? null
                : () => setState(() { _selectedRoute = null; _routeCheck = null; }), child: const Text('Start without route')),
            ],
            if (_directorRole) ...[
            TextField(controller: _address,
              decoration: const InputDecoration(labelText: 'Guide private IPv4')),
            const Text('Use the address on the shared Wi-Fi or hotspot. Connect guests to that network first; if the guide IP changes, end the room and start a fresh one.'),
            OutlinedButton(onPressed: _busy || _closing ? null : _findInterfaces,
              child: const Text('Find local Wi-Fi address')),
            if (_interfaces.isNotEmpty)
              Wrap(spacing: 6, children: [
                for (final address in _interfaces)
                  ActionChip(label: Text('${_interfaceNames[address] ?? 'LAN'} · $address'), onPressed: _busy ? null : () {
                    _address.text = address;
                  }),
              ]),
            if (_canKeepGuideAudio)
              SwitchListTile(contentPadding: EdgeInsets.zero,
                title: const Text('Keep microphone active in other apps'),
                subtitle: const Text('Allows live voice while opening Telegram or the photo picker. An ongoing notification can end the tour. Camera and location stop in background.'),
                value: _keepGuideAudio,
                onChanged: _busy || _closing ? null : (value) => setState(() => _keepGuideAudio = value)),
            FilledButton(onPressed: _busy || _closing ? null : _start,
              child: Text(_audioMode == RoomAudioMode.pcmProgram ? 'Start offline hotspot microphone' : 'Start guide microphone')),
            ],
            if (_guestRole) ...[
            if (_directorRole) const Divider(height: 32),
            TextField(controller: _invitation,
              decoration: const InputDecoration(labelText: 'Paste room invitation')),
            FilledButton(onPressed: _busy || _closing ? null : () => _join(),
              child: const Text('Join as guest')),
            ],
            if (_assistantRole) ...[
              if (_directorRole || _guestRole) const Divider(height: 32),
              const Text('Use a separate assistant invitation from the guide. Camera requires approval and explicit preview/publish.'),
              TextField(controller: _assistantInvite,
                decoration: const InputDecoration(labelText: 'Paste assistant invitation')),
              OutlinedButton(onPressed: _busy ? null : _requestCamera,
                child: const Text('Request camera access')),
            ],
          ],
          if (host != null) ...[
            const SizedBox(height: 16),
            Text('Invite guests', style: Theme.of(context).textTheme.titleLarge),
            if (_guideBackgroundActive)
              const Text('Live guide notification active · room stays open while switching apps.'),
            Center(child: Container(color: Colors.white, padding: const EdgeInsets.all(8),
              child: QrImageView(data: host.invitation, size: 190.0))),
            Text(host.server.supportsBrowserPcm
              ? (host.server.allowOpenBrowserJoin
                ? 'Scan QR or type the short address, then tap Join. No tour PIN needed.'
                : 'Scan QR to join directly, or type the short address and PIN.')
              : 'Scan QR or type the short address on the same Wi-Fi, then enter the PIN.'),
            if (host.audioMode == RoomAudioMode.rtcAudio || host.server.supportsBrowserPcm) ...[
              SelectableText(host.browserAddress, style: Theme.of(context).textTheme.headlineSmall),
              if (!host.server.allowOpenBrowserJoin)
                SelectableText('PIN: ${host.browserPin}', style: Theme.of(context).textTheme.titleLarge),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: 'http://${host.browserAddress}'));
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy short address')),
            ] else
              SelectableText(host.invitation),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: host.invitation));
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Invitation copied')));
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copy full QR link')),
            if (_guideBackgroundActive)
              OutlinedButton.icon(
                onPressed: () async {
                  try { await _guideBackground.shareInvitation(host.invitation); }
                  on Object {
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Share unavailable. Copy the guest link instead.')));
                  }
                },
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share guest link')),
            Text(host.audioMode == RoomAudioMode.pcmProgram
              ? 'Browser listeners use direct local HTTP audio. Native PCM test listeners are also supported.' : 'Browser guests and native test listeners use WebRTC microphone-only voice mode.'),
            if (host.capturePeak case final peak?) ...[
              const SizedBox(height: 8),
              Text('Microphone signal: ${peak == 0 ? '0 (silent)' : '$peak / 32768'}'),
              LinearProgressIndicator(value: (peak / 32768).clamp(0.0, 1.0).toDouble()),
              Text('Captured PCM blocks: ${host.captureFrames ?? 0}'),
            ],
            Text('Members: ${host.guests.length} / ${host.server.authority.capacity}'),
            for (final member in host.guests)
              ListTile(contentPadding: EdgeInsets.zero,
                title: Text('Guest ${member.number}'),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(member.connection.name),
                  if (host.programSend(member.id) case final sample?)
                    Text('Local send (recent 4 s): ${sample.submitted} submitted · ${sample.dropped} dropped'),
                ])),
            if (host.programFailed)
              const Text('Native source ended. End the room and start a new one explicitly.'),
            FilledButton(onPressed: _busy || host.programFailed ? null : () {
              host.setMuted(!host.muted); _changed();
            }, child: Text(host.audioMode == RoomAudioMode.pcmProgram ? (host.muted ? 'Unmute program' : 'Mute all program audio') : (host.muted ? 'Unmute microphone' : 'Mute microphone'))),
          ],
          if (host?.tour != null)
            LiveTourPanel(key: ObjectKey(host!.tour), tour: host.tour!),
          if (host?.coordination != null)
            DirectorCoordinationPanel(room: host!.coordination!),
          if (visual != null) ...[
            const Divider(height: 32),
            Text('Visual program', style: Theme.of(context).textTheme.titleLarge),
            Text('Voice priority: ${visual.quality.name}'),
            if (visual.hasVisual)
              OutlinedButton(onPressed: () => unawaited(visual.stopAllVisual()),
                child: const Text('Emergency voice only · end all visuals')),
            if (visual.quality == VisualQuality.voiceOnly)
              OutlinedButton(onPressed: _busy ? null : () => _visualAction(visual.resetQuality),
                child: const Text('Reset visual budget (manual)')),
            if (visual.quality != VisualQuality.voiceOnly)
              OutlinedButton(onPressed: _busy ? null : () => _visualAction(() => _chooseStill(visual)),
                child: const Text('Select educational PNG')),
            if (visual.still != null) ...[
              Image.memory(visual.still!.bytes, fit: BoxFit.contain,
                height: 180, gaplessPlayback: false),
              OutlinedButton(onPressed: _busy ? null : () => _visualAction(visual.pauseVideo),
                child: const Text('Clear image · voice only')),
            ],
            Text('Assistant camera', style: Theme.of(context).textTheme.titleMedium),
            if (camera == null && visual.quality != VisualQuality.voiceOnly) ...[
              OutlinedButton(onPressed: _busy ? null : () => _visualAction(() {
                _cameraInvitation = host!.issueCameraInvitation();
              }), child: const Text('Create assistant invitation')),
              if (_cameraInvitation != null && visual.invitation != null)
                SelectableText(_cameraInvitation!),
            ],
            if (camera != null) ...[
              Text('Camera: ${camera.state.name}${camera.selected ? ' · selected' : ''}'),
              if (camera.state == CameraState.requested)
                FilledButton(onPressed: _busy ? null : () => _visualAction(() => visual.approve(camera.sourceId)),
                  child: const Text('Approve assistant')),
              if (cameraStream != null) VideoPanel(stream: cameraStream),
              if (camera.state == CameraState.available && !camera.selected)
                FilledButton(onPressed: _busy ? null : () => _visualAction(() => visual.select(camera.sourceId)),
                  child: const Text('Select camera for guests')),
              if (camera.selected)
                OutlinedButton(onPressed: _busy ? null : () => _visualAction(visual.pauseVideo),
                  child: const Text('Pause guest video · keep preview')),
              OutlinedButton(onPressed: _busy ? null : () => _visualAction(() => visual.revoke(camera.sourceId)),
                child: const Text('Revoke camera')),
              Text('Video viewers: ${visual.subscribers} / ${visual.videoCapacity} (test limit)'),
            ],
          ],
          if (assistant != null) ...[
            Text(assistant.closed ? 'Camera access ended' : 'Assistant: ${assistant.status?.state.name ?? 'waiting'}'),
            const Text('No microphone or recording. Camera starts only on your action.'),
            if (assistantStream != null) VideoPanel(stream: assistantStream),
            FilledButton(onPressed: !_busy && assistant.canPreview
                ? () => _visualAction(assistant.startPreview) : null,
              child: const Text('Open private camera preview')),
            FilledButton(onPressed: !_busy && assistant.canPublish
                ? () => _visualAction(assistant.publish) : null,
              child: const Text('Send camera to director')),
            if (assistant.published)
              Text('Requested budget: ${assistant.status?.quality.name ?? 'waiting'}'),
            if (assistant.published)
              Text(assistant.status?.selected == true ? 'Camera selected for guests' : 'Camera sent to director · not selected'),
          ],
          if (guest != null) ...[
            const SizedBox(height: 16),
            Text('Connection: ${guest.connection.name}'),
            Text(guest.closed ? 'Membership ended; reconnect explicitly.' : guest.listening ? 'Listening authorized — audible output unverified.' : guest.receivedTrack ? (guest.audioMode == RoomAudioMode.pcmProgram ? 'Program channel received; listening paused until authorized.' : 'Track received; listening paused until authorized.')
                : (guest.audioMode == RoomAudioMode.pcmProgram ? 'Waiting for guide program channel.' : 'Waiting for guide audio track.')),
            if (guest.statusUnavailable) const Text('Room status unavailable. Rejoin if needed.'),
            if (guest.audioMode == RoomAudioMode.pcmProgram && guest.programHealth != null)
              ProgramFlowPanel(snapshot: guest.programHealth!, failure: guest.programFailure),

            if (guest.remote != null)
              Text(guest.audioMode == RoomAudioMode.pcmProgram ? (guest.remote!.hostMuted ? 'Program muted by guide' : 'PCM program authorized') : (guest.remote!.hostMuted ? 'Guide microphone muted' : 'Guide microphone enabled')),
            FilledButton(onPressed: _busy || guest.closed ? null : () => guest.setMuted(!guest.muted),
              child: Text(guest.muted ? 'Resume local listening' : 'Mute local listening')),
            if (widget.enableTour && guest.liveRoute != null)
              GuestLiveRoutePanel(snapshot: guest.liveRoute!),
            if (!guest.closed && guest.audioMode == RoomAudioMode.rtcAudio) AudioDiagnosticsPanel(key: ObjectKey(guest), read: guest.readAudioStats),
            if (widget.enableCoordination && !guest.closed)
              GuestCoordinationPanel(guest: guest),
            if (widget.enableVisual && guest.videoAllowed && !guest.videoActive)
              OutlinedButton(onPressed: _busy ? null : () => _visualAction(guest.startVideo),
                child: const Text('Watch selected camera')),
            if (guest.videoActive)
              OutlinedButton(onPressed: () => unawaited(guest.stopVideo()),
                child: const Text('Stop watching · keep audio')),
            if (guestStream != null) VideoPanel(stream: guestStream),
            if (widget.enableVisual && guest.stillAllowed && guest.still == null)
              OutlinedButton(onPressed: _busy || guest.stillLoading ? null : () => _visualAction(guest.loadStill),
                child: const Text('View selected educational image')),
            if (guest.still != null) ...[
              Image.memory(guest.still!.bytes, fit: BoxFit.contain, height: 180, gaplessPlayback: false,
                errorBuilder: (context, error, stackTrace) => const Text('Image unavailable')),
              OutlinedButton(onPressed: guest.clearStill, child: const Text('Hide image · keep audio')),
            ],
            OutlinedButton(onPressed: _busy ? null : () => _join(reconnect: true),
              child: const Text('Reconnect (new membership)')),
          ],
          if (host != null || guest != null || assistant != null)
            OutlinedButton(onPressed: _closing ? null : () => unawaited(_stop()),
              child: Text(host != null ? 'End room' : assistant != null ? 'End camera access' : 'Leave room')),
          if (_busy || _closing) const LinearProgressIndicator(),
        ],
      ),
    ));
  }
}

class RoutePreflightPanel extends StatelessWidget {
  const RoutePreflightPanel({super.key, required this.report, required this.programMode});
  final RouteAudioPreflight report;
  final bool programMode;
  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(12),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Route check · revision ${report.routeVersion}'),
      Text('${report.narrationStops} narration stops · ${report.verifiedStops} / ${report.configuredStops} soundtrack references verified locally'),
      if (report.unavailableStops > 0)
        Text('${report.unavailableStops} soundtrack references unavailable. Narration remains available.'),
      Text(programMode
        ? 'Soundtrack approval rechecks exact rights and content before output.'
        : 'Microphone-only mode cannot send soundtrack audio.'),
    ])));
}

/// Local packet/queue evidence only. No microphone, identifiers, clipboard,
/// persistent diagnostics or remote telemetry.
class ProgramFlowPanel extends StatelessWidget {
  const ProgramFlowPanel({super.key, required this.snapshot, this.failure});
  final PcmReceiveSnapshot snapshot;
  final PcmFailure? failure;
  @override
  Widget build(BuildContext context) {
    final state = switch (snapshot.flow) {
      PcmFlow.paused => 'Program paused',
      PcmFlow.waiting => 'Waiting for queue admission',
      PcmFlow.flowing => 'Program packets reaching local queue',
      PcmFlow.degraded => 'Program flow degraded · optional visuals paused',
      PcmFlow.stalled => 'Program stalled · checking room status',
      PcmFlow.failed => 'Program ended',
    };
    final reason = switch (failure) {
      PcmFailure.nativeSink => 'Native playback unavailable. Reconnect explicitly.',
      PcmFailure.noProgress => 'No local queue progress. Reconnect explicitly.',
      PcmFailure.connectionEnded => 'Connection ended. Reconnect explicitly.',
      PcmFailure.connectionTimeout => 'Connection timed out. Reconnect explicitly.',
      PcmFailure.statusUnavailable => 'Room status expired. Reconnect explicitly.',
      null => null,
    };
    return Card(child: Padding(padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(reason ?? state, style: Theme.of(context).textTheme.titleMedium),
        if (snapshot.intervalMs > 0 && failure == null) ...[
          Text('Recent interval (${snapshot.intervalMs} ms): ${snapshot.received} received · ${snapshot.queued} queued'),
          Text('Sequence gaps: ${snapshot.gaps} · late/duplicate: ${snapshot.late} · local drops: ${snapshot.localDrops}'),
        ],
        const Text('Queue admission is not audible playback. Gaps include sender skips. No end-to-end delay measurement.'),
      ])));
  }
}
