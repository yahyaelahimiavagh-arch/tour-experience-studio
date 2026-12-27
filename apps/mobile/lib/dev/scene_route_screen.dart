import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../domain.dart';
import '../location/director_location_controller.dart';
import '../location/geolocator_port.dart';
import '../location/location_port.dart';
import '../scenes/route_view.dart';
import '../scenes/route_schematic.dart';
import '../scenes/scene_engine.dart';

/// Development-only route: synthetic coordinates, no soundtrack files.
/// An injected port/route allows source widget tests without GPS calls.
class SceneRouteScreen extends StatefulWidget {
  const SceneRouteScreen({super.key, this.route, this.port, this.clock, this.verifyCue});
  final RouteView? route;
  final ForegroundLocationPort? port;
  final SessionClock? clock;
  final Future<void> Function(SceneSuggestion)? verifyCue;

  @override
  State<SceneRouteScreen> createState() => _SceneRouteScreenState();
}

class _SceneRouteScreenState extends State<SceneRouteScreen> with WidgetsBindingObserver {
  late final RouteView _route;
  late final DirectorLocationController _location;
  String? _feedback;
  bool _verifying = false;

  @override
  void initState() {
    super.initState();
    _route = widget.route ?? RouteView(id: 'synthetic-demo', version: 1,
      title: 'Sample route', stops: [
        RouteStop(title: 'Arrival', scene: RouteScene(id: 'arrival',
          assetId: 'arrival-placeholder', latitude: 0, longitude: 0,
          enterRadiusMeters: 35, exitRadiusMeters: 60)),
        RouteStop(title: 'Story stop', scene: RouteScene(id: 'story',
          assetId: 'story-placeholder', latitude: .0012, longitude: .0018,
          enterRadiusMeters: 40, exitRadiusMeters: 65)),
        RouteStop(title: 'Final stop', scene: RouteScene(id: 'final',
          assetId: 'final-placeholder', latitude: .002, longitude: .0004,
          enterRadiusMeters: 35, exitRadiusMeters: 60)),
      ]);
    _location = DirectorLocationController(role: SessionRole.director,
      engine: _route.createEngine(), port: widget.port ?? const GeolocatorPort(),
      clock: widget.clock ?? MonotonicSessionClock());
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _location.setForeground(false);
    }
    _location.addListener(_refresh);
  }

  void _refresh() { if (mounted) setState(() {}); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _location.setForeground(true);
    } else if (state == AppLifecycleState.inactive) {
      _location.onInactive();
    } else {
      _location.setForeground(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _location.removeListener(_refresh);
    _location.dispose();
    super.dispose();
  }

  String _locationStatus() => switch (_location.state) {
    DirectorLocationState.off => 'Location off',
    DirectorLocationState.requesting => 'Checking foreground permission',
    DirectorLocationState.waitingForFix => 'Waiting for a fresh location',
    DirectorLocationState.tracking => 'Location active · local only',
    DirectorLocationState.poorQuality => 'Location accuracy insufficient',
    DirectorLocationState.permissionDenied => 'Location permission denied',
    DirectorLocationState.permissionBlocked => 'Permission blocked; use system settings or manual selection',
    DirectorLocationState.serviceOff => 'Device location service is off',
    DirectorLocationState.unavailable => 'Location unavailable; choose a stop manually',
    DirectorLocationState.suspended => 'Location stopped while inactive',
  };

  void _select(String id) {
    setState(() => _feedback = null);
    if (_location.selectManually(id) == null) {
      setState(() => _feedback = 'No soundtrack assigned to this stop.');
    }
  }

  Future<void> _approve(SceneSuggestion cue) async {
    if (_verifying) return;
    final verifier = widget.verifyCue;
    if (verifier != null) {
      setState(() { _verifying = true; _feedback = null; });
      try {
        await verifier(cue);
      } catch (_) {
        if (mounted) setState(() {
          _verifying = false; _feedback = 'Soundtrack verification failed. Playback unavailable.';
        });
        return;
      }
      if (!mounted) return;
      setState(() => _verifying = false);
    }
    // Recheck exact prompt after asynchronous verification; it may have
    // expired, been skipped or been replaced by another director action.
    final approved = _location.approve(cue);
    if (mounted) setState(() => _feedback = approved == null
        ? 'Suggestion expired.' : 'Cue approved · playback unavailable.');
  }

  @override
  Widget build(BuildContext context) {
    final cue = _location.pending;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(appBar: AppBar(title: const Text('Route studio')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text(_route.title, style: Theme.of(context).textTheme.headlineSmall),
        const Text('Source preview · no live soundtrack playback'),
        const SizedBox(height: 12),
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          Icon(_location.enabled ? Icons.location_on : Icons.location_off_outlined,
            color: scheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(_locationStatus())),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: () {
              if (_location.enabled) { _location.disable(); }
              else { unawaited(_location.enable()); }
            },
            child: Text(_location.enabled ? 'Stop' : 'Enable GPS'),
          ),
        ]))),
        const SizedBox(height: 12),
        RouteSchematic(route: _route, latest: _location.latest,
          selectedSceneId: cue?.scene.id, onSelect: _select),
        const SizedBox(height: 16),
        if (cue != null)
          Card(color: scheme.primaryContainer,
            child: Padding(padding: const EdgeInsets.all(14), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(cue.origin == CueOrigin.location ? 'Location suggestion' : 'Manual selection',
                  style: Theme.of(context).textTheme.labelLarge),
                Text(_route.stops.firstWhere((s) => s.scene.id == cue.scene.id).title,
                  style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                const Text('Approval only prepares a cue; program audio is not connected.'),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  FilledButton(onPressed: _verifying ? null : () => _approve(cue),
                    child: Text(_verifying ? 'Verifying…' : 'Approve cue')),
                  OutlinedButton(onPressed: () => _location.skip(cue), child: const Text('Skip')),
                ]),
              ],
            )),
          ),
        if (_feedback != null) Padding(padding: const EdgeInsets.all(8), child: Text(_feedback!)),
        const SizedBox(height: 12),
        Text('Route stops', style: Theme.of(context).textTheme.titleLarge),
        for (var i = 0; i < _route.stops.length; i++)
          Card(child: ListTile(
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text(_route.stops[i].title),
            subtitle: Text(_route.stops[i].scene.assetId == null ? 'Narration only'
                : 'Scene · ${_route.stops[i].scene.enterRadiusMeters.round()} m trigger'),
            trailing: Icon(_route.stops[i].scene.assetId == null
                ? Icons.mic_none_outlined : Icons.music_note_outlined),
            onTap: () => _select(_route.stops[i].scene.id),
          )),
      ]),
    );
  }
}
