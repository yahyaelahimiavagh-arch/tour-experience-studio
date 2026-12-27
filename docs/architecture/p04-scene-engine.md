# P04 — Location-aware scenes

## Implemented deterministic rules (P04-T01)

`SceneEngine` consumes opt-in, timestamped director position observations on a monotonic session clock. It is independent of GPS APIs, mapping APIs, media playback, networking, and wall clock. No raw coordinates are persisted. Defaults (not measured device tuning): accuracy at most 35 m, 5 s maximum observation age and gap, 4 s scene dwell, 60 s cooldown. Route-specific circular entry and larger exit radii are explicit; invalid and duplicate scene IDs are rejected. Haversine distance handles longitude wraparound.

- Only observations whose accuracy circle fits entirely inside the entry radius accumulate continuous dwell. Invalid/stale/poor fixes, uncertainty and observation gaps clear the dwell; a confident outside fix is needed to rearm an already handled repeatable scene.
- A prompt has a particular route ID/version, scene ID, asset ID, origin and sequence. Overlap resolution is descending priority then stable scene ID. An existing valid prompt stays selected. No auto playback.
- Approval or skip is accepted only for the exact current prompt. Stale, replaced and already resolved prompts cannot be approved. GPS prompts expire using a control-thread timer even if the OS stops offering observations. Revoking location clears GPS suggestions, but manual choices remain available.
- Once approved/skipped, non-repeatable scenes will not suggest again during this route instance; repeatable scenes need a confident exit, cooldown, and renewed dwell. Manual selection may intentionally replay any scene regardless of location, and can replace a pending prompt.
- Approval returns an immutable cue request, **not** an on-air success. The future director controller must enforce session authority, verify the asset and require a real, ready studio program source before committing playback. `LiveStudioPort` stays unbound pending outbound injection; no fake speakers or music playback.

## Remaining P04 work

P04-T02: explicit permission, location provider lifecycle/error/quality and monotonic clock adapter on Android/iOS; do not request guest positioning. P04-T03: route visualization with provider-independent cached data, no dependency on paid maps, and an offline list/manual fallback. P04-T04: connect current-prompt approval to an authorized studio cue once the source is ready; surface blocked/unavailable and no silent automatic playback. This source change does not integrate an actual map, OS location provider, or ready studio port. All hardware proofs remain pending.
