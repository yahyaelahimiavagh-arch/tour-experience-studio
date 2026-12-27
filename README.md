# Tour Experience Studio

A mobile-first live experience platform for guided, in-person tours.

## Product goals

- Real-time guide narration to guests on their own phones.
- Local-network and online session modes.
- Location-aware audio scenes with director approval.
- Voice-first soundtrack mixing and optional assistant camera contributions.
- Simple guest experience, explicit permissions, and measured network capacity.

This project is under development. No supported production release or capacity claim exists yet.

## Development

- [Engineering master plan](MASTER_PLAN.md)
- [Agent and contribution instructions](AGENTS.md)
- [Task status](docs/TASK_LOG.md)
- [Domain and session contracts](docs/architecture/domain-contracts.md)
- [Architecture decisions](docs/adr/README.md)
- [Standalone design concept](docs/design/studio-concept.html) (download and open locally; simulated controls only)

Initial source lives in `apps/mobile`. Flutter SDK is required for Dart checks. No APK/AAB/IPA packaging, signing, store publication, public preview deployment, or paid infrastructure is part of foundation work.

```sh
cd apps/mobile
flutter pub get
flutter analyze
flutter test
```

The Flutter platform runner projects will be generated with the validated SDK after the foundational source and platform requirements are settled. These commands do not produce a distributable app.

## Public repository policy

Only public-safe implementation and engineering notes belong here. No credentials, vendor tokens, traveler data, private business strategy, or media without verified rights. No copying proprietary product assets or designs.

The working project name does not imply final branding. A license and distribution decision remain to be recorded.

## P01 feasibility work

See [the local media feasibility notes](docs/architecture/p01-feasibility.md). The optional source-only test harness is disabled by default, and its LAN/audio behavior remains unverified on devices. Native DSP unit tests: `sh scripts/test-native-mixer.sh`. The mixer is not yet integrated into the outbound WebRTC source.

## P02 local audio room

The next development-only source mode is documented in [P02 audio room](docs/architecture/p02-audio-room.md). It exposes a private room QR/paste invitation, anonymous guest membership, mute, status and explicit rejoin with a configurable five-slot test cap. Camera scanning and physical media/network proofs are still pending.

## P03 live audio studio

See [the studio source and outbound-audio gate](docs/architecture/p03-live-audio-studio.md). The native two-deck DSP and PCM16 boundary are tested separately; P02 room audio remains microphone-only until a real WebRTC program source is integrated.

## P04 scene rules

See [location-aware scene rules](docs/architecture/p04-scene-engine.md). A deterministic director-only domain engine now suggests route cues after confident dwell, prioritizes overlapping scenes, invalidates stale prompts and supports offline manual choice. The opt-in route studio now has a foreground location adapter and offline local route schematic/list. Native GPS permissions/runners, actual device tests, a street basemap, persistent route data and outbound soundtrack playback remain unverified or deferred. The Android capture-path follow-up remains a read-only diagnostic, not outbound injection.

## P05 route preparation

See [the route preparation and local revision contract](docs/architecture/p05-route-preparation.md). The opt-in editor prepares ordered stops, local authorized WAV references, trigger settings, immutable revisions and a guest itinerary. Real Android/iOS file selection, persistent device behavior and on-air soundtrack integration remain unverified.

## P06 visual studio

See [selected assistant camera source architecture](docs/architecture/p06-visual-studio.md). The opt-in trusted-LAN visual room adds distinct camera invitations and director approval, separate direct video-only WebRTC peers, revocable viewer tickets and voice-priority fallback. Physical capture/transport/rendering, adaptive bitrate, secure production signaling and still-image source switching remain pending.

P06 follow-up: optional audio-stats-driven video budget/voice-only suspension, and director-selected rights-confirmed small PNG educational stills with explicit authenticated guest fetch and source switching. Source-only candidates; camera encoder/RTCP behavior, native picker and physical media performance remain unverified.

P07 coordination development flag: `TES_ENABLE_COORDINATION=true` enables local director gathering point and announcements/acknowledgment, private moderated text questions and opt-in foreground approximate guest location (latest only, director-only, revoked/expired). Coordination UI EN/TR/FA/AR; full app localization and physical usability not yet verified. See docs/architecture/p07-coordination.md.

P08 online voice trial: `TES_ENABLE_ONLINE_ROOM=true` opens a separate HTTPS-based developer UI. No default URL or ICE provider is configured. Optional source-only Dart signaling service at `apps/mobile/bin/online_signal.dart`, runtime certificate and private provisioning secret required. Direct voice candidate; WAN/native/scale and full feature integration remain pending. See `docs/architecture/p08-online-transport.md`.

P09 controlled pilot: `TES_ENABLE_PILOT=true` opens an explicit developer workspace for independent modules, opt-in numeric receiver diagnostics and an in-memory field evidence sheet. See [P09 pilot runbook](docs/architecture/p09-pilot-hardening.md). Actual physical measurements, native mic + soundtrack injection, and integrated runtime remain pending.

P10 beta readiness: local route-history deletion, rights withdrawal/removal of stored audio, conservative storage quotas, enumerated support reports and a blocked-readiness screen in the pilot workspace. Source-only public path guard in CI; see [P10 readiness and privacy runbook](docs/architecture/p10-beta-readiness.md). Native integrated program, physical and production review gates are still open; no package authorized.

CORE-01: `TES_ENABLE_INTEGRATED_TOUR=true` opens the local integrated tour room with pinned route, opt-in shared planned itinerary/current stop, live membership/visual/coordination, local GPS and exact cue preparation controller. Typed native PCM program core is host-tested; actual WebRTC soundtrack injection remains blocked, and music approval stays disabled in the mic-only room. [Integration runbook](docs/architecture/core-integration-01.md).

CORE-02: opt-in Android-only PCM program candidate (integrated tour + `TES_ENABLE_PCM_PROGRAM=true`, explicit selection at both ends): typed native capture, DSP, encrypted WebRTC data-only transport and typed playback. Default RTP remains mic-only. Two-guest experimental cap; no APK, device proof, iOS or WAN integration. [Source lane and proof gate](docs/architecture/core-integration-02.md).

CORE-03: bounded PCM flow indicators, stale/backlog drops, queue-admission watchdog, safe explicit reconnect and local voice-first visual gating. No receiver delivery or audible-output claim; [flow/recovery proof gate](docs/architecture/core-integration-03.md).

CORE-04: integrated local role workspace, exact route audio preflight and disposable Android runner source/permission/plugin resolution check. No cross-build or app package. [Controlled Android test gate and remaining work](docs/architecture/core-integration-04.md).
