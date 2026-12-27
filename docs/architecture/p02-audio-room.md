# P02 — local audio room source implementation

This is a development-only room, not a production release. The previous one-listener P01 proof remains available independently. The new screen is opt-in with `--dart-define=TES_ENABLE_LAN_ROOM=true` on a future owner-authorized runner. No APK/AAB/IPA was produced.

## Local topology and invitation

- The guide chooses an explicit private IPv4 interface and intentionally activates one microphone. A local HTTP control server issues an ephemeral high-entropy invitation and anonymous, separate guest membership credentials.
- QR displays the complete private invitation. The current guest UI accepts a pasted invitation; camera scanning / platform deep links are not enabled until native runner/permission setup. The URI fragment is never automatically sent by normal HTTP requests.
- Each invited guest receives one distinct outbound audio peer. The prototype enforces a conservative **1–5 slot software cap**, not a real-device capacity promise. No external ICE servers or WAN service required by design, not yet proven on physical phones.
- The host is director by local control. Remote roles are guest only, including attempts to send privileged roles. Actual WebRTC adapter uses a send-only audio transceiver and checks answer SDP for one receive-only audio section; incoming host tracks are disabled defensively. This must be verified on hardware before relying on it.
- Local invitation and member tokens are ephemeral/in-memory. HTTP signaling is explicitly limited to an isolated, trusted LAN; it is vulnerable to on-path interference and is not production security. No real traveler data, credentials, camera, recording, or location is collected.

## Protocol v1

| Method/path | Authorization | Result |
|---|---|---|
| POST /v1/join | Invitation; role must be guest | Member ID, member token, anonymous session ID, per-peer offer |
| POST /v1/members/{id}/answer | That member token | One accepted answer; duplicate rejected |
| GET /v1/members/{id}/status | That member token | Host-observed connection, answered flag, guide mute and aggregate count |
| POST /v1/members/{id}/leave | That member token | Revoke membership and dispose peer |

Heartbeat every eight seconds while active; members expire after 60 seconds with a five-second cleanup sweep. While still developing platform interruption handling, reconnect is an explicit leave/rejoin that creates fresh credentials. It is not a claim of seamless audio continuity. UI reports peer connection state and track reception separately from audible playback.

Guide mute disables source track for guests. Guest mute disables remote receive track locally, without publishing. End stops the host capture and invalidates membership. Actual lifecycle, network transitions, mute/earphone output, screen-lock/foreground service and background behavior require device verification. P01 native mixer injection is still open, so the room publishes microphone voice only.

## Verification

Authority tests exercise authorization, capacity, separate member tokens, duplicate answer, expiry, heartbeat, leave/rejoin and end. Loopback HTTP tests exercise two guest identities with fake media, unauthorized role attempts, status and cleanup. SDP policy tests exercise direction and media restriction. These tests do not prove RTC media or LAN phone performance. Real camera scanning, multiple physical devices, actual audio and reconnect measurements remain open.
