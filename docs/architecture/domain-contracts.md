# Initial domain and protocol contract

Status: design baseline. Not a shipped network protocol.

## Session authority

Every command is scoped to a unique session ID, member ID, request ID, and protocol version. The authority validates membership, role permission, current state and replay/duplicate policy. A join code is an invitation, not proof of indefinite authorization. Transport disconnect is not equivalent to session termination.

Roles:
- Director: start/end session, approve contributors, select program feed, control soundtrack/cues and revoke permissions.
- Contributor: publish a specifically approved video source; microphone off by default.
- Guest: subscribe to authorized program, control personal playback, request approved interaction.
- Later organization/admin roles are outside room authority until explicitly implemented.

## State model

Session: created → active → ending → ended. Network state: disconnected / connecting / connected / reconnecting / failed. Keep connection state independent of session state.

Cue: idle → detected → pending approval → active → completed/skipped. Director manual stop/mute overrides automation. Repeated or overlapping geographic triggers must be deterministic. Every activation references a scene ID and immutable route version.

Source: requested → approved → available → on air → stopped/revoked. Only approved program sources are delivered. The selected video is distinct from program audio.

## Versioned domain entities

| Entity | Required identity / initial data |
|---|---|
| Route | routeId, version, title, ordered scene IDs |
| Scene | sceneId, routeVersion, trigger geometry/policy, priority, cooldown, asset refs, silence policy |
| Asset | assetId, mediaType, checksum, local ref, rights status, attribution |
| Session | sessionId, directorId, mode, status, routeVersion |
| Membership | memberId, sessionId, role, permitted actions, consent scopes |
| Cue event | eventId, sceneId, sessionId, routeVersion, state |
| Media source | sourceId, sessionId, publisherId, type, authorization/on-air state |

## Network/media boundary

Control events, source media, local storage, map/location adapters and UI are separate. Do not embed secrets or production URLs in source. No network implementation is implied by these contracts. Compatible protocol version, ephemeral authorization, event ordering, reconnect and security are proven in later tasks.

## Privacy

Microphone, camera, recording and guest location are off until explicitly enabled and authorized. End/revoke stops associated permissions. Avoid persistent raw media or location history by default.
