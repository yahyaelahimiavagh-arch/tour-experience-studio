import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../scenes/route_schematic.dart';
import '../tour/live_route.dart';
import '../tour/live_tour_controller.dart';

/// Lives inside the active director room — not a second session or preview.
class LiveTourPanel extends StatefulWidget {
  const LiveTourPanel({super.key, required this.tour});
  final LiveTourController tour;
  @override
  State<LiveTourPanel> createState() => _LiveTourPanelState();
}

class _LiveTourPanelState extends State<LiveTourPanel> {
  String? _feedback;
  LiveTourController get tour => widget.tour;
  Future<void> _approve() async {
    final cue = tour.location.pending;
    if (cue == null) return;
    final result = await tour.approve(cue);
    if (!mounted) return;
    setState(() => _feedback = switch (result) {
      TourCueResult.accepted => 'Program command accepted. Actual guest output still needs verification.',
      TourCueResult.unavailable => 'Outgoing music source unavailable. Narration remains live.',
      TourCueResult.expired => 'Suggestion changed or expired. Select it again.',
      TourCueResult.muted => 'Soundtrack is silenced. Allow a new cue explicitly.',
      TourCueResult.failed => 'Cue failed verification or activation. Music stopped; voice remains primary.',
      TourCueResult.busy => 'An earlier cue is being prepared.',
    });
  }
  void _select(String id) {
    final stop = tour.publisher.route.stops.firstWhere((s) => s.id == id);
    // A map tap is not a broadcast or current-stop announcement.
    if (tour.location.selectManually(id) == null) {
      setState(() => _feedback = stop.soundtrack == null
        ? 'Narration-only stop. Use Mark current to notify guests.' : 'Suggestion unavailable.');
    } else { setState(() => _feedback = null); }
  }
  @override
  Widget build(BuildContext context) {
    final route = tour.publisher.route, pending = tour.location.pending;
    final controls = tour.controls;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(height: 32),
      Text(route.title, style: Theme.of(context).textTheme.headlineSmall),
      Text('Pinned route · revision ${route.version}'),
      SwitchListTile(contentPadding: EdgeInsets.zero,
        title: const Text('Share planned route with connected guests'),
        subtitle: const Text('Static stop locations and notes only. Never live director GPS.'),
        value: tour.publisher.shared, onChanged: !tour.active ? null : (value) {
          try { tour.shareRoute(value); }
          catch (_) { setState(() => _feedback = 'Route too large or unavailable to share; voice is unaffected.'); }
        }),
      OutlinedButton(onPressed: !tour.active ? null : () {
        if (tour.location.enabled) { tour.location.disable(); }
        else { unawaited(tour.location.enable()); }
      }, child: Text(tour.location.enabled ? 'Stop director GPS' : 'Enable director GPS')),
      Text('GPS: ${tour.location.state.name} · local only'),
      RouteSchematic(route: route.toView(), latest: tour.location.latest,
        selectedSceneId: pending?.scene.id ?? tour.publisher.currentStopId, onSelect: _select),
      for (final stop in route.stops)
        Card(child: ListTile(title: Text(stop.title),
          subtitle: Text(tour.publisher.currentStopId == stop.id ? 'Current stop'
            : stop.soundtrack == null ? 'Narration only' : 'Soundtrack assigned'),
          onTap: tour.active ? () => _select(stop.id) : null,
          trailing: TextButton(onPressed: tour.active ? () {
            try { tour.markCurrent(stop.id); }
            catch (_) { setState(() => _feedback = 'Stop unavailable.'); }
          } : null, child: const Text('Mark current')))),
      const Divider(),
      Text('Program audio', style: Theme.of(context).textTheme.titleLarge),
      Text(tour.sourceReady ? 'Outgoing program adapter ready · device proof pending'
        : 'Microphone-only room. Native soundtrack injection unavailable.'),
      const Text('Mix settings apply on the next accepted cue; editing does not start music.'),
      Text('Soundtrack gain: ${(controls.soundtrackGain * 100).round()}%'),
      Slider(value: controls.soundtrackGain, onChanged: !tour.active || tour.busy ? null
        : (value) => tour.configure(controls.copyWith(soundtrackGain: value))),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Voice-priority ducking'),
        value: controls.ducking, onChanged: !tour.active || tour.busy ? null
          : (value) => tour.configure(controls.copyWith(ducking: value))),
      Text('Music level while speaking: ${(controls.duckGain * 100).round()}%'),
      Slider(value: controls.duckGain, onChanged: !tour.active || tour.busy ? null
        : (value) => tour.configure(controls.copyWith(duckGain: value))),
      Text('Crossfade: ${(controls.crossfadeMs / 1000).toStringAsFixed(1)} s'),
      Slider(value: controls.crossfadeMs.toDouble(), max: 10000, divisions: 20,
        onChanged: !tour.active || tour.busy ? null : (value) => tour.configure(controls.copyWith(crossfadeMs: value.round()))),
      if (pending != null) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Suggested: ${route.stops.firstWhere((s) => s.id == pending.scene.id).title}'),
          Text('Source: ${pending.origin.name} · requires exact approval'),
          FilledButton(onPressed: tour.sourceReady && tour.active && !tour.busy && !controls.soundtrackMuted
            ? _approve : null, child: Text(tour.busy ? 'Preparing cue…' : 'Approve soundtrack')),
          if (!tour.sourceReady) const Text('Approval disabled until actual program output is connected.'),
          OutlinedButton(onPressed: tour.active ? () => tour.location.skip(pending) : null,
            child: const Text('Skip cue')),
        ]))),
      if (tour.acceptedStop != null) const Text('Last program command accepted · audible output not verified'),
      OutlinedButton(onPressed: tour.active ? () => unawaited(tour.silence()) : null, child: const Text('Silence soundtrack')),
      if (controls.soundtrackMuted)
        TextButton(onPressed: tour.active && !tour.busy ? tour.allowNextCue : null,
          child: const Text('Allow next explicitly approved cue')),
      if (_feedback != null) Semantics(liveRegion: true, child: Text(_feedback!)),
    ]);
  }
}

class GuestLiveRoutePanel extends StatelessWidget {
  const GuestLiveRoutePanel({super.key, required this.snapshot});
  final LiveRouteSnapshot snapshot;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const Divider(height: 32),
    Text(snapshot.context.title, style: Theme.of(context).textTheme.headlineSmall),
    const Text('Shared planned itinerary · live positions are not included'),
    RouteSchematic(route: snapshot.toGuestView(), selectedSceneId: snapshot.currentStopId, showRings: false),
    for (final stop in snapshot.context.stops) ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(snapshot.currentStopId == stop.id ? Icons.location_on : Icons.place_outlined),
      title: Text(stop.title),
      subtitle: Text([if (snapshot.currentStopId == stop.id) 'Current stop (guide selected)', if (stop.note.isNotEmpty) stop.note].join('\n')),
    ),
  ]);
}
