import 'route_manifest.dart';

/// Fictional local coordinates and labels. No bundled audio, photos or
/// proprietary map tiles. Assign an explicitly authorized local track later.
RouteDraft syntheticDemoDraft() => RouteDraft(
  id: newRouteId(), baseVersion: 0, title: 'Sample walking route',
  stops: [
    PreparedStop(id: 'arrival', title: 'Arrival', guestNote: 'Meet the guide at the first stop.',
      latitude: 0, longitude: 0),
    PreparedStop(id: 'story', title: 'Story stop', guestNote: 'A short narration stop.',
      latitude: .0012, longitude: .0018, priority: 5),
    PreparedStop(id: 'finish', title: 'Final stop', guestNote: 'Group briefing and closing.',
      latitude: .002, longitude: .0004),
  ],
);
