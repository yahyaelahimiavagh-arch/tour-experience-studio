# P04 — Location-aware scenes

## Implemented deterministic rules (P04-T01)

`SceneEngine` consumes opt-in, timestamped director position observations on a monotonic session clock. It is independent of GPS APIs, mapping APIs, media playback, networking, and wall clock. No raw coordinates are persisted. Defaults (not measured device tuning): accuracy at most 35 m, 5 s maximum observation age and gap, 4 s scene dwell, 60 s cooldown. Route-specific circular entry and larger exit radii are explicit; invalid and duplicate scene IDs are rejected. Haversine distance handles longitude wraparound.

- Only observations whose accuracy circle fits entirely inside the entry radius accumulate continuous dwell. Invalid/stale/poor fixes, uncertainty and observation gaps clear the dwell; a confident outside fix is needed to rearm an already handled repeatable scene.
- A prompt has a particular route ID/version, scene ID, asset ID, origin and sequence. Overlap resolution is descending priority then stable scene ID. An existing valid prompt stays selected. No auto playback.
- Approval or skip is accepted only for the exact current prompt. Stale, replaced and already resolved prompts cannot be approved. GPS prompts expire using a control-thread timer even if the OS stops offering observations. Revoking location clears GPS suggestions, but manual choices remain available.
- Once approved/skipped, non-repeatable scenes will not suggest again during this route instance; repeatable scenes need a confident exit, cooldown, and renewed dwell. Manual selection may intentionally replay any scene regardless of location, and can replace a pending prompt.
- Approval returns an immutable cue request, **not** an on-air success. The future director controller must enforce session authority, verify the asset and require a real, ready studio program source before committing playback. `LiveStudioPort` stays unbound pending outbound injection; no fake speakers or music playback.

## P04-T02 — Foreground location adapter


The source adapter `GeolocatorPort` selects geolocator 14.0.2 as the initial pinned free location candidate (dependency resolution and analyzer checked in source CI). It uses the foreground permission request, service status and position streams. No Google Maps API, map key, paid service, guest location, network sync, background tracking, recording or location history. Satellite/fused location accuracy, timing, service changes and internet-disabled behavior remain physical-device gates.

`DirectorLocationController` is scoped to a local director and immutable route instance. It is off at construction, requires an explicit enable action, checks service availability before permission, and never automatically retries a denied/blocked request. An asynchronous generation token prevents subscription after disable/dispose/background while a platform permission dialog is pending. No second permission dialog can start until the outstanding operation settles. A timer expires GPS prompts and polls permission/service; revocation, errors, stream closure and inactive/background transitions shut down the subscriptions and clear the latest fix. Resuming does not automatically restart. An inactive permission-dialog transition may finish the permission request, but a stream only starts once the app is foreground-active; otherwise the director explicitly enables it again. Cleanup cancellation failures block re-enabling on that instance.

OS position timestamps are anchored to a monotonic session clock; cached pre-enable, future, stale, mocked, nonfinite and inaccurate fixes are rejected. A wall-clock shift over two seconds invalidates the anchor and stops positioning. Out-of-order observations cannot advance dwell. The single current accepted fix is kept only in memory during opt-in. The initial quality/clock thresholds are conservative defaults for later field tuning, not device measurements.

Final runner requirements (not generated here):
- Android: declare foreground `ACCESS_COARSE_LOCATION` and `ACCESS_FINE_LOCATION` permissions; no `ACCESS_BACKGROUND_LOCATION`, foreground location service or background location mode for this feature. Determine actual Gradle/target SDK compatibility during integrated runner creation.
- iOS: meaningful `NSLocationWhenInUseUsageDescription`, configure geolocator_apple's `BYPASS_PERMISSION_LOCATION_ALWAYS=1` as appropriate for the resolved version, no Always or background location entitlement. Verify actual permission UI on device.
- Test precise vs approximate, deny/blocked, service off, permission revoke, background/resume, battery, cold/warm fixes and WAN-disabled route traversal. Do not claim GPS availability based on fake-port tests.

## P04-T03 — Offline route visualization

`RouteView` holds local ordered stops and route identity/version (P05 will supply persistence/import). `SchematicProjection` maps short local routes north-up with longitude-wrap support, bounded geographic extent and a manual ordered list for empty/polar/wide routes. The Flutter route schematic draws stop numbers, entry/exit rings, straight connections between stops, and an optional current director marker/accuracy ring; it deliberately has no street basemap, tile cache, routing claims, external calls or Google Maps dependency. A director can select a cue from a point or the list, including with GPS disabled or unavailable. The screen is explicitly development-only under `TES_ENABLE_ROUTE_STUDIO`; default data is synthetic, with placeholder asset IDs and no media. No actual basemap/offline map tiles are implemented. P05 adds durable route manifest/editor and data preparation; a rights-compatible street basemap/provider can be considered separately if needed.

## P04-T04 — Approval preview and remaining actual playback integration

The route preview shows GPS/manual suggestions, exact-prompt approval and skip. Approval explicitly returns a cue request and reports playback unavailable; it cannot activate a real soundtrack. Final integration must enforce session authority, verify local rights/asset hash, select the inactive studio deck, respect current mute/stop state, and use a genuinely ready program source before allowing on-air confirmation. P01-T03/P03 native injection and cross-device proof remain mandatory. No APK/AAB/IPA or physical verification.
