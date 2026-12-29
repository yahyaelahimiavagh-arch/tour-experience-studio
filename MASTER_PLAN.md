# Tour Experience Studio — Public Engineering Master Plan v1.3

Status: browser-first architecture approved; owner-observed local voice playback over Wi-Fi and Android hotspot in the WEB-06 pilot. Production readiness, extended physical validation and the new resilience/hybrid/mesh gates are pending. This is the public technical roadmap; private strategy is maintained separately.

## Product contract

A director leads a physical tour through one session. Guests join and listen in their phone or laptop browsers without installing an app or creating an account. The director uses the native Flutter studio app. Approved assistants may contribute audio or video under explicit authority, subject to browser permission and secure-context requirements. The roadmap targets multiple authorized guide operators, resilient session takeover, simultaneous local and online delivery, and optional range-extension relays; none of these new capabilities is claimed implemented. The existing native guest remains a development/reference fallback, not a required traveler installation. Optional music scenes are triggered by location suggestions or manually, with director control. Voice remains primary and visual media is optional. No feature is considered released until its acceptance evidence is recorded.

## Architecture hypotheses

- Flutter/Dart for the director studio and portable domain logic. Serve a lightweight, self-contained guest web client directly from the director phone's local session server; private LAN IP and QR invitation are the entry point. No cloud dependency for the local guest path.
- Native platform bridges where microphone, audio DSP, WebRTC source injection, routing or lifecycle need them.
- Direct authenticated local HTTP PCM is the current browser pilot candidate after ICE difficulties on a phone hotspot; WebRTC remains a candidate for compatible secure/online media paths. Do not regress successful local playback while evaluating alternatives. Local signaling/transport, WAN-free operation, cross-platform hotspot behavior and fan-out capacity must be independently measured.
- Mix microphone and authorized soundtrack once at source for early trials; ensure actual outbound audio contains both. Duck music in response to voice activity, with smooth attack/release, limiter, manual override and immediate silence.
- Separate program video from main narration; approved contributor feed and director selection. Prefer audio if bandwidth falls.
- Scene trigger rule engine with GPS quality, dwell, hysteresis, duplicate suppression, priority and manual confirmation; cached content and manual fallback.
- Versioned local route manifests, authorized assets, SQLite/local files where justified; map-provider abstraction and rights-compatible offline data.
- Online transport and relay/SFU candidates only after local proofs and measured requirements. Hybrid output must branch from one authorized program source and leave the local path independent of WAN failures. Optional authenticated local relays may extend network coverage only after device/topology feasibility checks. No paid services authorized.

## Roles and privacy

Director controls the session, music and program; proposed Co-Director (co-admin) receives explicitly delegated permissions and may take over on authorized handoff. Assistant/contributor can publish only approved sources; an explicitly approved relay operator forwards only authorized program data, not administrative access. Guests subscribe and have local control. One active program authority at a time; no automatic microphone activation on handoff. Organization/content administration is deferred. Membership and permissions must be enforced by the session authority. Location, recording, microphone and camera require intentional activation and appropriate consent. No collection of raw personal data by default.

## Browser-first guest delivery (immediate priority)

The director starts a room and explicitly shares its local private IP/port and a session-scoped QR invitation. On the same trusted LAN or supported hotspot, guests open the browser page, tap Listen, and receive the guide's live audio. All guest assets must be served locally; no external CDN, account, app install, or internet required by the LAN path. Keep the existing media/session authority and do not duplicate the audio engine. Closed rooms invalidate invitations and end active access.

| Gate | Scope and evidence |
|---|---|
| WEB-01 | Minimal same-origin LAN guest page using existing authorized room/WebRTC mic-only signaling, explicit user-gesture playback, mute/leave and errors. Serve embedded assets from the guide app; reject invalid invitations and non-private binding. First physical test: director Android phone and laptop Chrome on trusted Wi-Fi, then with WAN disabled. |
| WEB-02 | QR/deep link, Android Chrome and iPhone Safari compatibility, hotspot/isolation behavior, reconnect and screen-lock limitations; measure latency and capacity. No compatibility or background guarantee until verified. |
| WEB-03 | Voice-first mixed program studio: validate browser PCM playback or compatible media track, ducking, fades, limiter, controls and rights-confirmed soundtrack. |
| WEB-04 | Smart routes: approved route itinerary/current stop, confident location cue suggestions, director approval, local map/rights-compatible offline assets and browser route context. |
| WEB-05 | Visual studio: approved still images and live video viewing, voice priority, and assistant publishing only with trusted secure context and explicit permission (native assistant fallback if necessary). |
| WEB-06 | Group coordination: announcements, meeting points, moderated questions, optional consent-based location (secure browser context required), role enforcement and expiry. |
| WEB-07 | Product refinement: accessible multilingual UI, production HTTPS/security, measured capacity/battery, cross-platform and online readiness. No paid infrastructure without approval. |

Local HTTP is a restricted trusted-network development mode, not a production security claim. WebRTC media encryption does not encrypt HTTP signaling; session credentials must be short-lived, scoped, excluded from logs and not sent to third parties. Avoid exposing privileged director controls or personal data to guest browsers. Preserve the native test receiver and earlier source gates; prioritize browser guest gates before further native guest UI expansion. Owner-reported Android-to-laptop Chrome voice playback with subjectively low delay and stable app switching in the 0.1.1 pilot are initial WEB-01 field evidence. After the WEB-06 PCM stability candidate, the owner confirmed audio on both Wi-Fi and phone hotspot. This is qualitative single-listener evidence, not measured delay, range, battery, capacity, iOS, background or production-security proof. Build iteration labels (e.g. WEB-06/0.1.6+7) in the task log are distinct from the roadmap's functional WEB-01–WEB-07 gates; the next field candidate is WEB-07 stability, not completion of the full WEB-07 product-refinement gate.

## Resilient tour delivery extension — approved roadmap, not implemented

Preserve the validated browser-first local voice workflow. Do not introduce cloud dependency, mandatory listener installation, automatic mobile-data use, or paid infrastructure. Implement one bounded gate at a time. Target use cases: physically present guests with no internet, authorized backup guide(s), and remote guests who have internet.

| Gate | Scope | Acceptance evidence before completion |
|---|---|---|
| STAB-01 — local reliability (next WEB-07 field candidate) | Background/lock behavior, same-session recovery, guide/guest diagnostics, no stale membership, deliberate end/mute, short IP/PIN and QR retained. | Real Android guide + browser listener: 15-minute continuous narration on Wi-Fi and hotspot with mobile data off where supported; app switching and screen lock; disconnect/reconnect, mute/end, no duplicate guest or unexpected mic use; record audio interruptions, P50/P95 mouth-to-ear latency, battery, and topology. Record limitations honestly. |
| STAB-02 — capacity and compatibility | Progress from current small pilot toward 5, 10, 20 and 30 real listeners, only as preceding stages pass. Test Android Chrome and iPhone Safari, Wi-Fi/hotspot, range, resource use and screen-lock behavior. | Physical distinct-device tests (tabs alone are not equivalent); measure actual sustained capacity, latency/loss/rebuffers, range, heat, battery, and graceful overload. Publish tested limits only; no promised participant count. |
| RES-01 — delegated guide roles | Director, up to 2–3 authorized co-admin candidates, assistant and guest; role-scoped join, revoke, mute and publish permissions; explicit planned handoff, single active program authority. | Authorization and revocation regression; two/three phones: handoff keeps logical tour ID and route/program state, previous authority cannot publish after transfer, no unintended microphone activation; listeners recover without duplicate membership. |
| RES-02 — failure recovery | Mirror minimal non-sensitive session state to approved standby; authenticated authority epoch/lease and expiry, conflict-safe partition behavior. Discover/advertise changed endpoint; manual fallback if topology is lost. | On shared reachable LAN, physically stop/kill main guide or simulate battery exhaustion; measure recovery gap and reject stale authority. On hotspot host shutdown demonstrate honest reconnect/new-link fallback, not uninterrupted continuity. Also test simultaneous takeover attempts, partition/rejoin, cancellation and End tour. |
| HYB-01 — dual-path prototype | One authorized audio program, independent local HTTP/browser lane and explicitly enabled secured online lane; evaluate bounded-cost relay/SFU/codec and uplink options only when local baseline passes. | Offline guests listen with no internet and remote browser receives same live program concurrently; prove no WAN dependence for local playback, no unauthorized guest access, explicit uplink selection and no hidden paid usage. |
| HYB-02 — hybrid resilience | Independent reconnect/health/latency per lane, bounded buffering and voice priority. Remote link scoped/expiring; account for online latency differences. | Drop WAN, throttle it, and restore it during a local tour; local speech stays intelligible and independent, remote listeners recover correctly; measure both paths' delay, bandwidth, resource cost and session end/revocation. No service spending or public deployment without separate approval. |
| MESH-01 — range feasibility | Compare network topologies: ordinary shared LAN, dedicated access point/repeater, device-native relay/mesh capabilities; no assumption a browser or normal hotspot can extend radio coverage. Only explicitly enrolled assistant devices, with native code if needed. | Measure baseline range vs relay range in controlled conditions; prove actual cross-segment reachability, supported simultaneous radio modes, hop latency, power and device compatibility. Reject topology if no measurable benefit or voice quality regresses. |
| MESH-02 — bounded authorized relays | If feasibility passes, implement read/forward-only relay role, signed/scoped short-lived authorization where supported, authenticated transport, hop budget, monotonic sequence/loop suppression, bounded queues, health and opt-in control; direct-path priority and failover. | Real multi-device multi-hop/relay test with movement, loss and relay departure; no loops, duplicate playback, unapproved forwarding or cross-tour leakage. Measure range gain, actual end-to-end delay, capacity and battery against direct mode. Browser-only guests stay supported; disable relay path if it degrades core voice. |

### Execution priority and constraints

1. STAB-01, then STAB-02 (incremental capacity and compatibility); keep existing Android guide/browser local path as the regression baseline.
2. RES-01 then RES-02. Session identity is separate from IP/port; physical hotspot shutdown can remove the only network, so seamless takeover is conditional on network reachability. Favor an explicit authorized transfer over unsafe election during a network partition.
3. Continue the existing voice-first audio studio and smart route/visual/coordination functional gates without weakening the stability baseline. Validate microphone + rights-confirmed audio mix, ducking/limiter and route cues before claiming them.
4. HYB-01 then HYB-02, reusing P08 online authority/transport work and production security requirements. Local listeners must never be redirected to the internet by default.
5. MESH-01 then MESH-02 only after feasibility. The aim is measurable coverage improvement, not mandatory peer-to-peer forwarding by every guest. Additional hardware, paid services or public rollout require separate owner approval.
6. P09/P10 field hardening and release readiness. All new gates begin as planned; source work, lab tests, and owner reports must remain distinguishable from verified product capabilities.

## Roadmap and acceptance gates

| Phase | Tasks |
|---|---|
| P00 Foundation | T01 repository and public-safe plan; T02 contracts/ADR; T03 minimal source and checks; T04 local concept |
| P01 Feasibility | T01 mic capture / playback; T02 LAN voice with internet disabled; T03 outbound mic + media mix; T04 measured device/scale decision |
| P02 Audio session | T01 join/leave; T02 voice/mute/status; T03 authorization; T04 interruption/reconnect; RES-01/02 delegated guide authority and recoverable handoff |
| P03 Audio studio | T01 authorized assets; T02 mixing/gain/fades; T03 ducking and limiter; T04 controls and diagnostics |
| P04 Scene engine | T01 deterministic rules; T02 location adapter; T03 route map/offline fallback; T04 approval and cue integration |
| P05 Route preparation | T01 draft scene editor; T02 versioned manifests/cache; T03 guest context; T04 synthetic demonstration route |
| P06 Visual studio | T01 contributor invite/preview; T02 selected assistant video; T03 adaptive video/audio priority; T04 approved still media and switching |
| P07 Coordination | T01 gathering points/announcements; T02 optional location with revoke; T03 moderated questions; T04 localization/accessibility |
| P08 Online transport | T01 online authority; T02 topology and cost comparison; T03 chosen transport; T04 load/reconnect evidence; HYB-01/02 concurrent local/remote delivery |
| P09 Pilot hardening | T01 preflight; T02 latency/resource/capacity measurements; T03 controlled route scenario; T04 defect fixes and regression checks; STAB-01/02 baseline and physical scale |
| P10 Beta readiness | T01 privacy/rights; T02 performance and applicable store readiness; T03 diagnostics/support/rollback; T04 owner-authorized package |
| P11 Conditional expansion | T01 organization tools; T02 advanced media; T03 captions/localization; T04 validated integrations; MESH-01/02 conditional range extension |

### Release policy

Work on source, static analysis and relevant automated tests without routine distributable builds. Do not package an APK/AAB/IPA, publish a preview, sign or distribute an app until explicitly requested. Essential real-device proofs remain gates; record unverified tasks honestly. Do not substitute synthetic tests for physical networking or audio measurements. The owner may authorize a narrowly scoped test runner when essential.

### Token-efficient execution and owner verification

- Implement the requested task directly using the connected GitHub integration and terminal. Keep context, tool calls, and reports focused; do not repeat work that the owner can perform.
- When opening a pull request or starting an authorized test build, immediately return the direct PR or Actions link and any necessary manual instructions. Do not wait for, poll, or repeatedly check CI, PR checks, build results, or merge status.
- The owner handles routine result inspection, downloads, installation, physical testing, and any manual GitHub actions. Investigate results only when the owner explicitly requests it or reports a failure.
- Run only relevant, non-redundant local checks needed before submitting changes. Avoid unnecessary review cycles, confirmations, status messages, and speculative work.
- This handoff policy does not waive acceptance gates or security/release restrictions. Record pending results as unverified; never claim a build, merge, or hardware test succeeded without evidence. Do not bypass required checks or branch protections.

### Definition of done

Changed source is implemented, relevant checks are passed, documentation and acceptance evidence are updated, and critical regressions are not known. For device-dependent work, a physical test is required before that part is marked verified. Report blockers rather than silently claiming completion.

Current task status: docs/TASK_LOG.md. Architecture decisions: docs/adr/README.md.

## Core integration follow-ups (after P10 source checks)

CORE-01 pinned route/room and real PCM program core; CORE-02 opt-in Android typed PCM data-only program source; CORE-03 bounded flow/recovery; CORE-04 role entry, route preflight and disposable Android runner source stage. These original integration gates were source-only. The active Android pilot now uses direct local HTTP PCM with a small test capacity; larger capacities and the full mixed program remain unverified. An explicit owner-authorized Android debug test package is required for physical proof; neither source CI nor operator observations authorize it. iOS, online mixed media, street/offline map, scale, localization and production security/store gates remain separate. See the [CORE-04 field plan](docs/architecture/core-integration-04.md).
