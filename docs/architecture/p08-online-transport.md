# P08 — independent online voice trial (source gate)

## T01 — HTTPS remote authority

Explicit development flag `TES_ENABLE_ONLINE_ROOM=true`. Local P02/P06/P07 remains selected by its existing flags, with private IPv4 HTTP and empty ICE config; no automatic mode switch or credentials/network calls from local mode. Online origin must be HTTPS; HTTP allowed only by explicit source test flag on 127.0.0.1. Client uses platform TLS trust, no redirects, no custom certificate bypass, authorization header (not query), distinct 256-bit random room/member/invite secrets, operator provisioning token from runtime input. No bundled server, STUN/TURN provider or credential. Invitation fragment is deliberately shareable only by director. Lock/rotate affects new joins; specific member removal/end invalidates grants. No automatic reconnect: use a new membership.

Source authority limits 4 active rooms / 5 guests per room (not performance proof), director and guest lease 45 s, absolute negotiation 90 s, room lifetime 4 h. Monotonic expiry; one single-direction audio SDP <=8 KiB, explicit sendonly/recvonly, DTLS-SRTP and SHA256 fingerprint, single use offer/answer; discard SDP after its negotiation step. Server bounds body 96 KiB, 32 in-flight requests, per-source-IP 30 requests/s (128 transient IP buckets, short expiry). Authenticated HTTPS control plane only. No user accounts, persistent credentials/media/logs, cross-room list or remote media publisher. No claims of production security: operator provisioning is a trial secret, production account/permission, certificate lifecycle, distributed rate/load/DoS handling, privacy/PII logging review and security assessment remain open. On-path HTTPS protections do not make a hostile endpoint trusted. TLS service needs a trusted certificate at actual origin; no deployment authorized.

Source command (operator-managed development machine only, no secret/certificate in repo):

```sh
# After resolving Flutter dependencies; run from apps/mobile.
# Supply TES_TLS_CERT, TES_TLS_KEY, TES_PROVISIONING_TOKEN via private runtime environment.
# TLS certificate and key must match; provisioning token must be 64 lowercase hex chars.
# Default bind 127.0.0.1:8443. Do not expose this trial publicly.
dart run bin/online_signal.dart
```

CLI uses Dart core TLS server, no paid dependencies. A persistent Dart process is required; no assumption a shared PHP hosting plan can run it. TLS fixture is generated only in temp during tests and deleted.

## T02 — topology and symbolic bandwidth comparison

No vendor chosen, pricing quote, paid account, API purchase or deployment. Compare technical shapes before measured requirements. Illustrative voice rate **40 kbit/s per listener including assumed transport overhead**, not a codec measurement. N listeners and H hours: one direction per stream `40 * 3600 * H / 8 / 1,000,000 = 0.018 * H GB` (decimal units). At 50 listeners, 1 hour, ~0.9 GB outgoing voice; 100 listeners ~1.8 GB. These counts are sizing examples outside current 5-guest trial, not supported capacity. Actual payload/headers, FEC, retransmissions, silence, SIM traffic, NAT, CPU, video change costs.

| Topology | Guide upload | Media server egress | Tradeoff |
|---|---|---|---|
| Direct WebRTC peer per guest, HTTPS signaling | N × rate | none for direct media | Minimal server traffic; mobile upload/encoder fan-out and CGNAT constraints. |
| TURN-relayed direct peers | N × rate | N × rate (plus comparable ingress) for relayed peers | NAT fallback, relay bandwidth, doesn't solve guide fan-out. Short-lived relay credentials and quality/cost controls needed. |
| SFU one guide stream / N receivers | roughly one stream, subject to layers | N × rate + ingress/overhead | Reduces guide upload, server capacity/maintenance/egress; candidate only after physical proof. |
| Buffered HTTP media distribution | roughly one stream | N × rate (cache-dependent) | Can scale distribution, extra buffering unsuitable for unmeasured live narration latency. Not selected. |

Select direct WebRTC audio trial for source compatibility and no default relay cost. Optional manually entered STUN/TURN URLs and runtime credentials on each device; no cloud service dependency by default; direct over WAN without suitable ICE endpoints may fail. No actual network traversal, server capacity or prices measured. If device trials show guide upload or NAT issues, benchmark TURN and SFU; no paid commitment without owner approval.

## T03/T04 — source transport and evidence

Independent online director controller provisions a room only on explicit action, opens one mic with the existing WebRTC host media (injectable peer factory; LAN defaults unchanged). Poll control plane every 2 s; per-member asynchronous negotiation does not block director lease polling; guest has receive-only peer and no camera/mic capture. Authenticated offer/answer exchange, director applies answer then activates; guest enables listening only for its active grant, honors local/host mute. Lost control plane or peer explicitly stops/ends; member removal closes cooperative peers when polled, not instantaneous cryptographic remote revocation. No automatic LAN failover, no reusing old guest tokens. App background/inactive cancels startup and closes online sessions; OS permission dialog may require a second explicit start. Reconnect creates new membership, not ICE restart/automatic continuity. Online mode is mic-only; P06 camera/still, P07 coordination/location, P05 route and P03 mix not connected here. Real native SDP compatibility, WAN/CGNAT, latency, relay selection/cost, physical background behavior, and load/reconnect in field remain pending.

Source tests: authority 4 × 5 synthetic members (not benchmark), permission/SDP/lease/lock/rotate, real loopback HTTP signaling with fake audio ports, no redirect, TLS required, ephemeral loopback TLS certificate verified by trusted test client and rejected by default client. No remote service deployed, no APK/AAB/IPA generated. P01/P03 physical mix injection remains critical.
