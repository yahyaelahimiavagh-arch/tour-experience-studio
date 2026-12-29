# Task log

Phase P00 — foundation. Source-only development. No distributable app artifacts.

| Task | Status | Evidence / remaining checks |
|---|---|---|
| P00-T01 | Complete | Public-safe README, master plan and agent policy established; repository visibility deliberately public. |
| P00-T02 | Complete | Initial roles, state model, domain boundaries and ADR register written. |
| P00-T03 | Source checks passed | Flutter 3.50.4 analyzer and role/widget tests pass in P01 CI. Platform runner generation is deliberately deferred; no installable build produced. |
| P00-T04 | Awaiting owner review | Standalone local-only concept for Director, Contributor and Guest, no claims of working media. Owner can review when convenient. |

Next: P01-T01/P01-T02 technical media and LAN feasibility spikes. Do not claim verified microphone, LAN or playback behavior without real devices. Do not produce a release package.

When new work is completed, append task ID, changed paths, commit SHA, actual checks and unresolved blockers. Avoid endless reviews.

## P01 — feasibility source implementation

| Task | Status | Actual evidence / remaining verification |
|---|---|---|
| P01-T01 | Source implemented; device check pending | Opt-in mic-only capture/stop/mute and receive-track harness; actual device microphone/playback not tested. |
| P01-T02 | Source implemented; device check pending | Single-guest local signaling + WebRTC candidate (no external ICE). Loopback signaling/authentication tests passed in CI; real LAN with WAN disabled not verified. |
| P01-T03 | Partial | Native PCM mixer implemented and native unit tests pass. Audio injection into outbound WebRTC track and actual mixed output are not implemented/verified. |
| P01-T04 | Awaiting device evidence | No measured phone latency, capacity, battery, thermal or audio-route claim. See feasibility test sequence. |

P00 CI follow-up: SDK 3.50.4 previously resolved dependencies; analyzer failed on the framework's Material import deprecation. Pin tested SDK and apply narrowly scoped compatibility annotation. P01 PR #1 CI run 52115962486 passed: Flutter analyzer no issues, all 8 Dart tests passed, C++ mixer tests passed. Flutter 3.50.4 resolved flutter_webrtc 1.8.0; pin that exact verified candidate. No distributable app artifacts. Physical gate remains open.

## P02 — local audio room source implementation

| Task | Status | Actual evidence / remaining verification |
|---|---|---|
| P02-T01 | Source checks passed; device pending | Room creation, separate guest memberships, QR invitation display, paste-to-join and explicit leave. Native camera scanning/deep links deferred. |
| P02-T02 | Source checks passed; device pending | One mic source per room, peer per guest, guide/guest mute and connection state. Audible playback and capacity unverified on devices. |
| P02-T03 | Source checks passed; device pending | Ephemeral invitation/member tokens, authority checks, guest-only join, rejected duplicate answers, send-only host and receive-only-answer policy. Trusted LAN only; no production secure signaling claim. |
| P02-T04 | Partial | Heartbeat/lease expiry, end/revoke, explicit reconnect as a new membership. Platform interruption, background behavior and measured recovery pending. |

P02 is available only via the development flag. The five-slot software cap is a deliberately conservative test setting, not proven hardware capacity. P01 audio-mix injection and physical gates remain open. No APK/AAB/IPA. See docs/architecture/p02-audio-room.md.

P02 PR #2 merged at `6aee28a82b6ebb162d383b9445e05f907c04daea`. CI run 52118259617 passed: Flutter analyzer no issues, 14 Dart tests passed, native mixer tests passed. Source checks include authority, protocol and SDP-policy tests with synthetic data. Actual phones, QR camera scan, audio output, physical capacity and WAN-free behavior remain unverified. Next: P03 studio core, while maintaining the P01 outbound mixer injection gate.

## P03 — live audio studio source implementation

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P03-T01 | Source checks passed; platform pending | Explicit rights confirmation, bounded local WAV import, SHA-256 integrity, manifest and 480-frame reader. Native file picker/resampling deferred. |
| P03-T02 | Native DSP tests passed; injection pending | Two-deck crossfade/retarget, independent gain/mute and C PCM16 callback boundary. Outgoing WebRTC program does not yet use it. |
| P03-T03 | Native DSP tests passed; device pending | Hysteresis/hold, ducking, gain ramps, voice-first peak protection and output meters; controlled fixture evidence only, no production lookahead limiter. |
| P03-T04 | Source checks passed; injection pending | Opt-in configuration preview, validated studio controls and blocked live commands until a program source is ready. Actual live meters/remote playback not available. |

P03 documents the critical P01-T03 integration gate; P02 room currently sends mic only. No protected music fetched, no music played through the phone speaker as a workaround. Source-level capability inspection of the already-resolved WebRTC package added to CI. No app packages.

P03 PR #3 merged at `a70a5b77a9d22b38d737eebe071bcf4861767633`. CI run 52119754124 passed: Flutter analyzer no issues, 18 Dart tests passed, original mixer and studio DSP/PCM16 bridge tests passed. Resolved crypto 3.0.8. The installed flutter_webrtc 1.8.0 Android source inventory reveals `FlutterWebRTCPlugin.getAudioProcessingController()`, `MethodCallHandlerImpl.setAudioProcessingFactory(...)` usage and `AudioProcessingAdapter.ExternalAudioFrameProcessing` registration/callback symbols. This is a promising native processing candidate, not proof of capture direction, buffer layout, or successful outbound injection. Next resolve the specific capture-processing route and frame format, then integrate the tested DSP; actual device verification requires owner-authorized runner. P04 domain cue work can proceed independently without claiming P01-T03 complete.

## P03 capture follow-up and P04 — scene rules

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P01-T03 / P03-T02/T04 | Partial; capture candidate narrowed | Exact flutter_webrtc v1.8.0 capture-post-processing hook located. Read-only Android probe source added, no sample mutation. Exact SDK format/ownership, actual runner registration, JNI injection and remote program verification remain open. |
| P04-T01 | Source checks passed; device pending | Deterministic engine with monotonic fixes, accuracy/dwell, exit hysteresis, cooldown, overlap priority, stale-prompt rejection and manual choice. Synthetic tests, no real GPS. |
| P04-T02 | Pending | OS location adapter with permission/revoke and lifecycle. |
| P04-T03 | Pending | Route visualization and offline map/list fallback. |
| P04-T04 | Partial | Exact current-prompt approval/skip and immutable cue request; director session authority and real studio source integration pending. |

No APK/AAB/IPA, paid dependency, media asset, device proof or live playback. Next: GPS adapter and route visualization; retain the outbound mixer gate.

PR #4 merged at `1a1b09cc06a1f8be2a03d4e1c5ce84351550873a`. Source checks run 52124433156 passed: Flutter analyzer reported no issues; existing Dart suite plus six scene-engine tests passed; Android read-only capture probe host callback test passed against the resolved plugin adapter/controller and signature-only factory fixture; native DSP tests passed. Device GPS, map, cue playback, JNI and actual outbound mixing are unverified/unimplemented as scoped above. No app package.

## P04 — foreground location and offline route view follow-up

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P04-T02 | Source checks passed; device pending | Pinned geolocator foreground adapter, director-only opt-in lifecycle, cancellation generation, stale/poor/mocked sample rejection, timestamp anchoring, permission/service checks, in-memory-only current fix. Android/iOS runner permissions and physical location/airplane-mode checks pending. |
| P04-T03 | Source checks passed; device pending | Provider-independent, synthetic ordered route and bounded north-up offline schematic, entrance/exit rings, selectable stops, director marker and list fallback. Not street basemap/navigation; persistent route data P05. |
| P04-T04 | Partial | Development route screen now exposes exact-prompt manual/GPS suggestion, approval/skip and honest playback-unavailable state. Real studio cue and authority integration remain open. |

No paid cloud/maps service, location data persistence/upload, native runner or distributable artifact. P01-T03 remains mic-only. Next: P05 versioned manifest/route preparation and source-safe approved cue integration.

PR #5 merged at `aaa0065eacbd32c636c83da93aa503c227123ed7`. CI run 52126124807 passed: geolocator 14.0.2 resolved, Flutter analyzer had no issues, all 35 Dart tests passed (11 new location/route tests), Android read-only capture host test and C++ mixer tests passed. Earlier strict typing/Material compatibility and widget viewport test issues were corrected. The final widget test demonstrates selecting a route pin and approving a cue with zero platform-location calls. No physical GPS, map provider, native runner, real program soundtrack or distribution artifact verified/produced.

## P05 — route preparation source

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P05-T01 | Source checks passed; device pending | Draft editor, ordered stop CRUD/reorder, validated coordinates and trigger policy, narration-only stops, local WAV chooser and explicit rights import. Native picker and UI on device pending. |
| P05-T02 | Source checks passed; device pending | Bounded schema/versioned private JSON cache, optimistic revision, immutable prior versions, damaged-head status, atomic staging and exact authorized audio hashes. Real device storage/crash proof pending. |
| P05-T03 | Source checks passed; device pending | Allowlisted guest DTO and read-only itinerary/version history; guest delivery via authorized session pending. |
| P05-T04 | Source checks passed; device pending | Fictional route draft and synthetic silence test fixtures, saved director/manual route preview and cue-time asset/revision preflight. Actual GPS, transport and on-air mixer still pending. |
| P04-T04 | Partial | Saved-manifest exact cue asset/hash verification before consuming current prompt, no unbound playback or on-air claim. Room authority + actual native program source still open. |

No APK/AAB/IPA, map key, paid dependency, copyrighted media, live-location history or public distribution; route and audio data remain app-private. Next: P06 visual studio, retaining critical P01/P03 native injection and real-device gates.

PR #6 merged at `729ae7c72c942f243b82765c7696d45fbaa95c76`. CI run 52127662130 passed: path_provider 2.1.7 and file_selector 1.0.3 resolved; Flutter analyzer no issues; 47 Dart tests passed (12 new tests for versioned store, route schema, cue preflight, rights-confirmed stream import, guest allowlist, and Flutter stop/guest widgets); Android read-only capture host test and C++ mixer tests passed. All storage and media fixtures were local and synthetic. Native picker/device filesystem/GPS/guest delivery, direct WebRTC mixer injection and actual on-air program playback remain unverified. No APK/AAB/IPA.

## P06 — visual studio first source gate

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P06-T01 | Source checks passed; device pending | Separate one-time assistant invitation, distinct grant, local director approval, explicit video-only local preview/publish, foreground/lease termination. Native camera permission/preview unverified. |
| P06-T02 | Source checks passed; device pending | Director preview + selected source, authenticated direct assistant-to-guest video SDP jobs, one video track direction gate, scoped tickets/epoch, optional guest renderer. Exact pinned Android plugin cannot forward remote tracks through addTrack/addTransceiver/replaceTrack, so no director media relay. Physical three-phone playback/WAN-free proof pending. |
| P06-T03 | Partial | Separate audio/video peers, conservative 640×360/15 fps requested profile and two viewer software cap, audio connection/status degradation revokes video grant, manual voice-only pause, periodic cooperative remote shutdown. No measured adaptive bitrate, latency or capacity. |
| P06-T04 | Pending | Authorized still-image sources and switching. |

Trust boundary remains development-only private LAN; remote peer stop occurs via grant poll, not instantaneous cryptographic revocation. No paid services, no recordings, no APK/AAB/IPA. Native soundtrack injection remains open. Next: P06 voice-priority/adaptive/still-source follow-up.

PR #7 merged at `42bd797e0573e7131901e11fff4ec5815de58d06`. CI run 52129746446 passed: Flutter analyzer no issues, 54 Dart tests passed (7 new video authority/SDP/lease and loopback director-camera-guest tests), Android read-only capture host test and C++ mixer tests passed. These tests verify the control plane and state transitions, not physical video delivery or media quality. P06-T03/T04 and native device evidence remain open. No APK/AAB/IPA.

## P06 — voice priority and educational still source (follow-up)

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P06-T03 | Source checks passed; device pending | Director samples remote-inbound audio stats every four seconds; conservative tier/unknown/severe policy; initial and reduced video-only RTP sender caps, native rejection closes optional peers, manual emergency stop, no automatic recovery. Real RTCP/encoder behavior, bandwidth, thresholds/latency and capacity unverified. |
| P06-T04 | Source checks passed; device pending | Local rights-confirmed PNG decode/re-encode, bounded normalized image, single selected source/epoch, authorized explicit guest fetch, hash, rate limits, switch/clear/background. Physical native picker and image delivery/render pending. |

No APK/AAB/IPA, paid service, media recording or public user assets. P01/P03 actual mix injection and other physical device gates remain open. Next: P07 coordination source.

PR #8 merged at `99e24a8b7c700f7cf8daa883c6b9a147cab68c91`. Final CI run 52131231419 passed: Flutter analyzer no issues, 61 Dart tests passed (7 new tests for voice telemetry and policy, bounded PNG normalization, authority throttles and actual loopback HTTP image selection/fetch/switch/suspension with fake audio/video). Android read-only capture host test and C++ mixer tests passed. Prior analysis callback compatibility and Flutter test-binding HTTP interception were corrected; the independent image decoder tests and real loopback HTTP tests both pass. No physical camera/encoder/RTCP/voice latency evidence or distribution artifact. P06 source gate complete; physical validation remains pending.

## P07 — group coordination first source gate

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P07-T01 | Source checks passed; device pending | Director-only gathering point and announcement, exact acknowledgment, guest-only status DTO, bounded text and expiry. Real tour delivery/native usability pending. |
| P07-T02 | Source checks passed; device pending | Director allow switch + guest explicit foreground consent, approximate latest-only GPS, monotonic consent/revoke, disconnect/expiry, private director list and approximate distance; physical GPS/revocation and map integration pending. |
| P07-T03 | Source checks passed; device pending | Bounded one pending text question per guest, cooldown, private reply/dismiss/withdraw and role isolation; real session test pending. |
| P07-T04 | Partial | Coordination panel labels EN/TR/FA/AR, RTL, accessible native controls/live region; enlarged-text/RTL widget test passed; other screens/localization persistence/device accessibility remain open. |

P07 first source gate only; no user coordinates/records committed, no paid services, no APK/AAB/IPA. Existing trusted LAN development boundary persists. P01/P03 actual mic + soundtrack mix injection and native performance/device gates remain open.

PR #9 merged at `8ba41441d872a320ef5c83dfb834015610d09830`. Final CI run 52132792839 passed: Flutter analyzer no issues, 71 Dart tests passed (10 new authority, real loopback HTTP with fake audio, location consent/lifecycle/filter/revoke race and enlarged-text RTL widget tests), Android read-only capture host test and C++ mixer tests passed. The preceding Material compatibility annotation and unused-import warnings were corrected. No physical GPS, background/permission behavior, screen reader, real traveler network or real map measured. T04 app-wide localization remains partial. Next: P08 online transport source while carrying forward P01/P03 and P07 unfinished physical/integration gates. No APK/AAB/IPA.

## P08 — online voice first source gate

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P08-T01 | Source checks passed; device pending | Separate HTTPS trial signaling service and ephemeral room/guest authority, runtime operator secret, strict DTLS audio-only SDP, scoped tokens, lease and size/rate bounds, no default service. Production identity/security audit and deployment remain pending. |
| P08-T02 | Source comparison | Direct peer / TURN / SFU / buffered distribution tradeoffs and illustrative bandwidth assumptions; no current vendor pricing or contract. Measured requirements and cost decision pending. |
| P08-T03 | Source checks passed; device pending | Explicit separate online mic-only director/listener UI and WebRTC adapters, operator ICE config, no auto failover, independent LAN. Real WAN/CGNAT/ICE/native playback and integrated music/visual/coordination remain pending. |
| P08-T04 | Source checks passed; field measurements pending | Synthetic capacity/lease, actual loopback signaling with fake media, TLS fixture and redirect/credential isolation; actual load/latency/reconnect unverified. |

No external service, paid API or distribution artifact. P01/P03 native actual soundtrack injection remains open. Next: P09 pilot hardening source and measured-proof preparation.

PR #10 merged at `8db58a9c9603ff9b11fa13b5b12829be280e7de7`. CI run 52135118421 passed: Flutter analyzer no issues, 78 Dart tests passed (7 new online authority, SDP/HTTPS/ICE, synthetic 4-room/20-member bounds, lease/invite isolation, real loopback HTTP with fake media controller, redirect and ephemeral HTTPS certificate trust tests); Android read-only capture host test and C++ mixer tests passed. HTTPS fixture accepted only by test client configured with its ephemeral trust root; default online client rejected the untrusted cert. Source trial only, no public endpoint, WAN/native ICE/media/actual load measured, no pricing quote or paid commitment. P01/P03 mix injection and P07 partial localization remain open. P08 source gate complete with all physical/production gates carried forward.

## P09 — controlled pilot hardening

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P09-T01 | Source checks passed; device pending | Explicit pilot workspace and controlled device preflight; physical devices and authorized runner pending. |
| P09-T02 | Source checks passed; measurement pending | Opt-in bounded numeric receiver telemetry and manual evidence; actual mouth-to-ear delay, visual lag, resource and capacity measurements unmeasured. |
| P09-T03 | Source checks passed; field pending | Controlled sequence, separate development screens and observation sheet. Integrated route-to-live-mix and actual field trial blocked. |
| P09-T04 | Source checks passed; device pending | Local receive authorization and lifecycle gate, invalidation of late starts, independent source cleanup, regression tests for mixed unknown/degraded voice policy. Physical verification pending. |

Native C++ mixer unit checks passed locally. Flutter and resolved plugin source checks require the CI environment; no physical tests performed. No APK/AAB/IPA or paid service. P01/P03 native actual soundtrack injection, integrated runtime, P07 app-wide localization and all device-dependent gates remain open.

PR #11 merged at `18955428437e41e4a0129aeb24cf2686b7140db2`. CI run 52139996903 passed: Flutter analyzer no issues, 89 Dart tests passed (11 new numeric statistics, sampling generation, receive authorization, start cancellation, alternating unsafe voice priority, evidence and pilot entry widget tests); Android read-only capture host test and C++ mixer tests passed. Physical testing, integrated runtime and actual outbound soundtrack remain unverified. No APK/AAB/IPA. Next P10 source readiness with unresolved native/field gates carried forward.

## P10 — source-only beta readiness

| Task | Status | Evidence / remaining verification |
|---|---|---|
| P10-T01 | Source checks passed; production review pending | Explicit delete all route revisions/matching partials with head check and writer lock; audio rights withdrawal including damaged/orphan copies; bounded reads and link checks. Native backups/secure erasure/production privacy and rights review unverified. |
| P10-T02 | Source checks passed; physical/store pending | New-save quota 256 route revision/stage files and 32 MiB; new audio imports 128 IDs/256 MiB, per-file limit retained, bounded stream/chunks, serialized asset mutation; path-name source guard. Actual native performance and current store review pending. |
| P10-T03 | Source checks passed; operational proof pending | Read-only blocked readiness screen and explicit enum-only issue clipboard export, privacy data inventory and incident/source rollback runbook. No automatic support upload, deployed rollback or native diagnostics audit. |
| P10-T04 | Blocked / not requested | No APK/AAB/IPA: native outgoing soundtrack injection, integrated tour runtime, actual platform/device/network proof, production review and explicit owner package authorization required. |

Local source filename-policy self-tests and scan, and native C++ mixer checks passed. Flutter checks require CI. No external service, paid API, package, release or store upload. P11 conditional expansion deferred until core integration and required evidence.

PR #12 merged at `f899cf28f9caec7bada368d61852f9c465f6b727`. CI run 52141315069 passed: Flutter analyzer no issues, 101 Dart tests passed (12 new route revision deletion, link safety, quota, audio withdrawal, damaged/partial inventory, concurrent asset writer, readiness/support and widget tests); read-only Android capture host check, C++ mixer tests and source-only filename guard passed. No binary, live security audit, physical device measurements or store submission. P10-T04 remains blocked/not authorized; next engineering priority: native outgoing program mix and integrated route-to-live program, not P11 optional expansion.

## CORE-01 — local route/room integration follow-up (P01/P03/P04/P05)

| Task | Status | Evidence / remaining verification |
|---|---|---|
| CORE-01-T01 | Source checks passed; device pending | Integrated local room with immutable saved route selected before start; director GPS/map/current stop, studio preferences/cue actions, existing mic, visual and coordination controls. Guest static itinerary is opt-in, bounded and member-scoped; actual delivery on phones pending. |
| CORE-01-T02 | Source checks passed; native port pending | Generation-aware cue controller verifies exact revision/hash before preparation and again before commit; stale/background/close/revoke/cancel fail closed. Production program port intentionally unbound; fake port tests are logic only. |
| CORE-01-T03 | Source host tests passed; platform pending | Real typed PCM16 program core with bounded prefill/decks, DSP ducking/crossfade, generation cancellation, underrun/missing mic and stop; native C++ synthetic frame tests passed locally. No real WebRTC capture injection. |
| CORE-01-T04 | Blocked | Exact native callback contract inaccessible via GitHub; actual outgoing program transport adapter and Android/iOS native runners, physical media and resource proof pending. Online integration, release and owner package authorization remain open. |

Source-only filename guard and native mixer/program tests passed locally. No APK/AAB/IPA, paid service, protected media or actual field trial.

PR #13 merged at `2799b2607f52bbc425ccdf73a2c92ceb4bdcd876`. CI run 52143021038 passed: Flutter analyzer no issues, 111 Dart tests passed (10 new strict static route wire, real loopback membership/route scope, unbound source, exact prepared cue, asset withdrawal, stale suggestion, close race, fail-closed cancellation and read-only guest map tests); Android read-only capture host check, C++ DSP/typed program tests and source-only filename guard passed. No verified native outbound injection: WebRTC remains mic-only, no installable binary, actual handset or WAN media evidence. CORE-01-T04 remains blocked; exact pinned SDK contract or an explicitly reviewed typed capture/transport adapter is needed before native program integration.


## CORE-02 — typed Android PCM program lane

| Task | Status | Evidence / remaining verification |
|---|---|---|
| CORE-02-T01 | Source checks passed; device pending | Explicit Android-only mode, room negotiation, fixed bounded data-only DTLS/SCTP program packets; ordinary WebRTC mic-only mode stays default. Native network proof pending. |
| CORE-02-T02 | Source checks passed; device pending | Actual typed AudioRecord → JNI program DSP → ephemeral mixed PCM sender; verified WAV prefill/generation controls; AudioTrack receiver with consent/lifecycle gates. Native runner, registration and real routing pending. |
| CORE-02-T03 | Source checks passed; device pending | Host DSP/JNI, packet and SDP, mode/member authorization, staged cue and receiver gates. No package or device. |
| CORE-02-T04 | Awaiting device verification | Real mic + authorized cue, duck/crossfade, mute/leave/interruption, no-WAN delivery and measured two-member resource/audio evidence required. iOS/online and production security/capacity remain open. |

See [CORE-02 architecture](architecture/core-integration-02.md). This separately selected raw PCM lane does not inject into the WebRTC RTP audio track. No release, external music, paid service or physical proof.

PR #14 merged at `72801caa9a3141cb24caf3c9e2c002c8cd354619`. CI run 52145417573 passed both jobs: Flutter analyzer no issues, 117 Dart tests passed (6 new packet/wrap, SDP restrictions, loopback mode/member authorization with fake media, typed source/cue controls and playback gate tests), Android read-only capture host check, actual host JNI bridge synthetic PCM test, Android plugin Java compilation against API 36 and Flutter embedding, native DSP/program tests and source-only filename guard. Java source compilation is not Gradle/NDK runner verification. No APK/AAB/IPA or device/WAN media proof. Next: complete bounded integration/validation planning, then one explicitly authorized integrated runner for field verification; do not claim product readiness or expand paid services. GitHub Actions reported Node.js 20 deprecation for checkout@v4; future maintenance item, not a test failure.

## CORE-03 — bounded PCM flow / recovery

| Task | Status | Evidence / remaining verification |
|---|---|---|
| CORE-03-T01 | Source checks passed; device pending | Local sender pressure buckets and stale/backlog rejection; mute/connect generation gate, exact peer retirement. Missing device measurements; good local counters remain unknown delivery. |
| CORE-03-T02 | Source checks passed; device pending | Receiver per-authorization bounded counts, queue-admission watchdog and fresh-state refresh; terminal close and shared cleanup with explicit rejoin; typed native playback writes. Physical audio output not verified. |
| CORE-03-T03 | Source checks passed; device pending | Voice-first local visual gating, visible sender/receiver and terminal status; no exported telemetry. Actual camera/audio coexistence pending. |
| CORE-03-T04 | Source checks passed; device pending | Synthetic regression, host DSP/JNI, Android Java SDK source check, no binary/phone verification. |

[Architecture and physical proof gates](architecture/core-integration-03.md). The 2/12/15 s watchdogs and 40 ms sender age are source-level candidate limits, not physical measurements. Android PCM remains opt-in with two listener cap, iOS/online, native runner, real audio and security gates pending.

PR #15 merged at `ec5eb97c16d05fcc46ee0be98d7f3e0abe00dbc7`. CI run 52148149660 passed both jobs: Flutter analyzer no issues (corrected project-consistent Material deprecation annotation on new widget test), 126 Dart tests passed (9 new bounded flow/sequence/local pressure/deadline/watchdog/mute generation/native queue refusal/concurrent close/widget tests), read-only capture host check, host synthetic JNI bridge, Android Java source against API 36 and Flutter embedding, actual native DSP tests and source filename guard. No APK/AAB/IPA, Android Gradle/NDK or installed runner, actual hardware/audio, receiver-to-host feedback, real latency, camera coexistence, iOS or WAN program proof. Next: consolidate source readiness and runner/field validation gate; no package until owner authorizes. No supported capacity or production-security claim.

## CORE-04 — integrated role entry and controlled Android runner preflight

| Task | Status | Evidence / remaining verification |
|---|---|---|
| CORE-04-T01 | Source checks passed; device pending | Passive role-specific local entry and explicit session teardown before role change; existing controls reused and protocol authority unchanged. |
| CORE-04-T02 | Source checks passed; device pending | Exact revision local audio preflight with deduplicated verification, advisory unavailable-cue counts and live re-verification. Shared in-memory evidence and detailed readiness blockers. |
| CORE-04-T03 | Disposable runner source checks passed; build/device pending | Disposable pinned Flutter Android template source, debug manifest/permission policy, path and plugin metadata verification. No Gradle/NDK app build or binary. |
| CORE-04-T04 | Awaiting owner authorization / devices | First narrowly scoped Android field validation only after explicit package approval; physical proof, camera coexistence, iOS/WAN/map/security and scale open. |

See [field plan](architecture/core-integration-04.md). No package, signing, service spending, real traveler trial or store release.

PR #16 merged at `c030c2e4968e59db4f2e82ade9abfa37c289f6b2`. CI run 52149464033 passed both jobs: Flutter analyzer no issues, 131 Dart tests passed (5 new role-entry/passive guide, duplicate-hash/withdrawal, cancellation and preflight display tests), host capture/JNI/native DSP checks, Android Java source compilation, filename guard, two Python manifest/Gradle policy tests and actual disposable Flutter 3.50.4 Android source template generation with five required plugin metadata resolutions. Temporary stage deleted; no Gradle/NDK build, signing, APK/AAB/IPA, installed runner or physical evidence. Native PCM remains Android-only candidate; host receiver delivery feedback, capacity, iOS, online mixed program, real map, QR scanning, language/accessibility and production security/store readiness remain open. Next field gate requires explicit owner approval of a narrowly scoped Android debug test package; otherwise continue source-only work, no package without authorization.

## WEB-01 — browser-first local voice receiver

| Task | Status | Evidence / remaining verification |
|---|---|---|
| WEB-01-T01 | Source implemented; CI/device pending | Existing private /room QR link serves embedded HTML/CSS/JS on the guide phone in microphone-only mode. Same-origin authenticated room protocol, exact Host/Origin checks, no external assets or capture, explicit join/play/mute/leave, bounded ICE/status timeouts and cleanup. Native receiver retained. |
| WEB-01-T02 | Synthetic JS tests passed locally; Flutter checks pending | Node VM mocks verify receive-only answer, authorization before sound, mute/leave, invalid invitation, delayed join cancellation and rejection of publishing SDP. Dart HTTP route/security tests added. No actual browser or device exercised. |
| WEB-01-T03 | Owner-authorized test build requested; result pending | Reuse Android debug pilot runner, guide and laptop on trusted Wi-Fi. Open full QR URL (fragment required), tap Join & listen, Play audio if prompted. Test audible voice, guide/local mute, leave, and WAN-disabled Wi-Fi; initial Chrome target only. No verified fan-out, hotspot/iOS, PCM browser mixing, route/media or production security yet. |

### WEB-01 field observation and lifecycle correction

- Owner-reported Android guide to laptop Chrome voice playback successful, with subjectively very low latency. This is a real operator observation, not an independently measured delay, scale or WAN-free result.
- Defect reproduced by owner: switching to Telegram to transfer the invitation, or choosing a PNG via Android's system picker, ended the room and removed the QR. The old foreground-only lifecycle policy intentionally closed the session on hidden/paused.
- Source fix: explicit RTC guide background switch and native Android microphone-type foreground service with ongoing notification and End tour action. Preserve the same room and invitation only after service readiness; close on detach/service stop, no automatic restart; native guest and experimental PCM remain foreground-only. Camera, still sharing and location authorization remain foreground-scoped. Picker commits only to the original active room after resume. Notification permission required for background mode, with foreground-only fallback.
- Version 0.1.1+2, separate stability artifact. Synthetic browser tests and runner policy tests passed locally; new Flutter lifecycle test and Android service compilation/physical telemetry pending. Owner retest: copy link, switch to Telegram, return without QR change; confirm live/continuous laptop audio and notification; pick PNG then verify same QR and local still; test End tour from notification and verify microphone/room stop. Browser image rendering, screen lock, process death, battery and full production security are not yet verified. No new paid services.

## WEB-02 — browser network recovery and shared-LAN field gate

- Owner reported the 0.1.1 Android stability pilot worked after the previous app-switching correction. Initial Chrome live voice and QR persistence are owner-observed; quantitative latency, actual WAN-free/hotspot, multiple physical devices and long-running/lock behavior are not verified.
- WEB-02 source: browser prioritizes recovery of its existing connection, then at most two bounded automatic attempts per explicit Join. On transient loss, playback is muted; retire the previous authenticated membership before requesting a new one. A failed release does not allocate another slot, user Leave cancels retries, initial or explicit authorization rejection requires manual action, and a changed session cannot be adopted automatically. Local mute is carried across recovery. No storage, credentials logging or external network dependency.
- Guest connection details expose inbound RTP packet count, loss and arrival jitter when available, not mouth-to-ear delay. Guide scan labels LAN interfaces and clears stale selections when a new network is detected; the Android system share chooser can send the invitation explicitly while the foreground service preserves the room. Same-LAN bound IP changes still require a new room/invitation.
- Six Node VM synthetic tests passed locally, including recovery/retirement and no additional allocation on unreachable release, local mute preservation, and cancellation. Java/Flutter checks and 0.1.2+3 APK pending owner inspection. Real-device acceptance: trusted Wi-Fi, WAN disabled separately, then phone hotspot with mobile data off where Android permits it; use same laptop Chrome with two to five separate tabs as a first multi-membership test (not proof of physical device scale). Disconnect/reconnect laptop Wi-Fi during guide speech; verify bounded recovery or manual Join, no duplicate membership and guide mute/leave. Use headphones to avoid feedback; report if hotspot blocks peers. Android guest Chrome, Safari/iPhone, screen lock, notification end, measured delay/battery and production security remain pending. Initial capacity limit five is unmeasured, not a supported group capacity.

## WEB-03 — short link and offline-hotspot correction
- Owner reports Android hotspot (mobile data unavailable) serves the browser page, but Join remains connecting. Physical audio is not verified in this topology.
- Source candidate: preferred port 8080 with fall-back, root-page PIN and retained full QR invitation, scoped PIN throttling, local mDNS alternatives from observed private IPs, explicit connection stages and bounded initial ICE retry after known member retirement.
- Eight Node VM browser tests passed (including manual PIN, initial ICE retry and original QR/recovery paths); Dart checks are queued in the pilot workflow. Physical Android-hotspot audio remains awaiting owner test. See architecture/web-03-hotspot.md.

## WEB-04 — direct HTTP PCM hotspot candidate
- Owner's WEB-03 screenshots show HTTP/PIN and membership successful; guide connecting, browser ICE checking then local audio link failure; no audible output.
- Existing Android native PCM capture now supplies a separate authenticated same-origin HTTP stream for browser guests. No ICE, no cloud. Direct PCM default on integrated Android guide; prior RTC and native PCM options retained. Two-listener cap, foreground-only, trusted LAN unencrypted pilot, physical proof pending. See architecture/web-04-direct-hotspot.md.

- Ten Node VM browser tests passed locally, including direct PCM framing, playback gate, mute, bounded burst and prior RTC paths. Dart server loopback and Flutter Android build queued; field confirmation required.

## WEB-05 — audible source and background guide
- Owner physical WEB-04: browser showed connected, 649 PCM packets and zero drops; no audible voice; app switch ended foreground-only guide. Direct local transport observed, no evidence of speech in payload or output.
- Narration-only PCM uses raw Android MIC rather than VoiceCommunication/mixer; route mixing retained. Both endpoints expose capture/signal and scheduled counts; browser schedules 40-ms blocks with bounded horizon, adjustable gain and deliberate local speaker beep.
- Explicit Android guide notification may preserve the exact native PCM capture on app switching; no guest playback or capture without live service, End/detach/service loss stop capture. Prior RTC lane remains. Physical voice and life-cycle verification pending. See architecture/web-05-audible-background.md.

- Eleven synthetic browser tests passed, including direct PCM four-block scheduling, bounded bursts, mute/leave, isolated speaker test and prior RTC tests. Android compilation and physical capture/background are not yet verified.

## WEB-06 — continuous offline audio candidate
- Owner confirms WEB-05 speech arrives on both trusted Wi-Fi and Android hotspot, but is audibly intermittent/clicking. Background continuity is still unverified.
- Native capture retains up to 120 ms of short main-thread scheduling delays (same packet format), HTTP coalesces writes at 40 ms with at most 200 ms unsent per listener, and the browser starts with 240 ms of audio reserve, uses contiguous audio-clock scheduling and bounded 640 ms queue. Short sequence gaps use interpolation, longer gaps rebuffer; explicit mute resets playback. Diagnostics distinguish missing packets, local drops and rebuffer events.
- Twelve local Node synthetic tests pass, including variable arrival, sequence gap, underrun, overflow, authorization and mute. Loopback burst regression added for CI. Android compilation and physical audio continuity, measured delay and background/lock verification remain pending. Candidate 0.1.6+7 for owner field test only.

## Roadmap v1.3 — owner-approved resilience and dual-path extension (2026-12-29)

Owner reports the current local audio pilot plays speech over both ordinary Wi-Fi and Android hotspot. Qualitative observation only: prolonged audio quality, measured latency, range, battery, background/lock, guest compatibility and capacity remain open. The owner approved adding authorized backup/co-admin takeover, simultaneous online + offline playback, and conditional relay/mesh coverage extension to the master plan. This is a roadmap-only change, not a feature implementation or new build.

| Gate | Status | Next acceptance action |
|---|---|---|
| STAB-01 | Next field gate | WEB-07 reliability candidate: 15-minute local runs, background, reconnect, controls, latency and battery evidence. |
| STAB-02 | Planned | Incremental real-device 5/10/20/30 target stages, cross-platform, range and measured safe limits. |
| RES-01/02 | Planned | Explicit scoped co-admin role and single-authority takeover; shared-LAN and lost-hotspot physical cases. |
| HYB-01/02 | Planned | Simultaneous independent local and secured remote paths, WAN disruption/recovery, costs and opt-in policy. |
| MESH-01/02 | Conditional / planned | Compare real topology feasibility before any authorized bounded relay implementation; demonstrate measurable range gain and no voice regression. |

No code changes, APK packaging, production release or spending in this documentation update. See [Master Plan v1.3](../MASTER_PLAN.md#resilient-tour-delivery-extension--approved-roadmap-not-implemented).

## WEB-07 — STAB-01 reliability candidate (0.1.7+8)

- Direct PCM transports can reopen under the original authenticated member. A lost transport retains only the existing lease-bound membership; explicit Leave, lease expiry and guide End retire it. The server replaces an earlier direct response atomically, stops its outgoing queue and ignores obsolete response cleanup. No new session, PIN, or duplicate membership on automatic recovery.
- Browser uses four bounded attempts (1/2/4/5 s backoff, six-second stream header deadline); preserves local mute and volume, clears stale audio/partial frames, never automatically joins a different session; terminal authorization errors require explicit rejoin. Successful stable playback restores retry budget, and reconnect count is exposed. Existing WEB-06 audio scheduler and transport queue sizes are retained.
- Android explicit foreground guide microphone service acquires a partial CPU wake lock only while active; normal WAKE_LOCK permission, release on service destruction or startup error. No Wi-Fi/mesh behavior, screen-on requirement, microphone restart, hidden capture, or background guarantee. Battery cost remains to be measured; guide must end tour explicitly.
- 17 local Node synthetic tests passed (five new recovery, cancellation, expiry, bounded retries and session identity tests); added Dart loopback replacement/retired-membership assertion and included background policy test in focused pilot workflow. Flutter/Android compilation and the real STAB-01 field gate remain pending.
- Owner field checklist: 15 minutes speech on Wi-Fi and hotspot with mobile data off; lock guide phone / switch apps and check same QR, audio and notification. While guide speaks, disconnect listener Wi-Fi for 5–10 seconds and reconnect to same network; check automatic recovery under same member, mute and End from guide notification. Record reconnect, missing/drop/rebuffer, subjective continuity, actual delay if possible, and battery. The browser may suspend audio on lock; tap Play if required. Changed IP or expired session requires a fresh invitation. No production release or capacity claim.

### WEB-07 owner field observation — 2026-12-29 (STAB-01 partial pass)

The owner reports approximately 10 minutes of continuous usable voice from the Android guide to the laptop browser, including switching to Telegram, locking the guide phone's screen, returning to another app while transmission continued, disconnecting/reconnecting the listener Wi-Fi with successful recovery, and walking out of the room without audible instability. Screenshots show the browser connected to direct hotspot audio and the guide foreground-service notification with microphone indicator. This is owner-reported field evidence, not a measured duration log, verified range, end-to-end latency, battery drain, guest count beyond the observed laptop, or proof of the internet/WAN state during this particular run. Earlier WEB-06 owner evidence separately confirms voice in Wi-Fi and hotspot modes.

STAB-01 substantially validated for this specific setup, but the designated 15-minute full runs in both network modes, measured latency/battery, mute and explicit End tour from the notification (including microphone release), and cross-platform/scale evidence are still pending. Preserve WEB-07 as the current field baseline. Next: complete the remaining small checks and then STAB-02 capacity in bounded stages. Tabs may serve as a same-device membership/load smoke test only; real distinct listeners and safe hotspot capacity must be measured separately. No production-readiness or supported range/capacity claim.

## WEB-08 — owner-requested PIN-free admission and adaptive latency candidate (0.1.8+9)

- The owner reports perceptible speech delay roughly the duration of a short spoken phrase in the current baseline. This is qualitative, not a timed measurement. Prior WEB-07 was stable for the observed setup; do not trade reliability for an unmeasured latency promise.
- Direct PCM guest page now defaults to Fast adaptive playback: 120 ms initial reserve, 25 ms initial scheduling lead, 100 ms scheduling horizon, bounded live queue; real underruns/long sequence gaps raise reserve in 40 ms steps up to 240 ms. Manual Stable mode restores the WEB-07 240 ms reserve, 40 ms lead, 180 ms horizon and 640 ms queue. Keep native capture, 40 ms HTTP pacing, 40 ms contiguous buffers, recovery and member authority unchanged. Display reserve and estimated buffered audio, not mouth-to-ear latency. No claim yet for actual delay or audible continuity.
- QR retains credential-in-fragment, no manual PIN. Guide can explicitly opt into Join without PIN before starting a direct PCM trusted-LAN room, enabling the short address + Join button without a credential. Only same-origin/private LAN browser guest admission is open, content-type/capacity/rate limits remain, issued per-member credentials still required for stream/status/leave; no token is embedded in assets. PIN mode remains default; no change to hotspot network password, native guest or contributor authorization. Anyone on the trusted network with the short address can join an opted-in room; not public deployment.
- 20 local Node synthetic tests passed (new explicit open/locked admission and adaptive reserve/Stable fallback tests). Added Dart loopback admission/security/capacity tests; Flutter/Android checks and physical listening comparison pending. Capacity expansion remains STAB-02 next, not part of this targeted iteration.
- Field test: opt into Join without PIN, start new room, connect laptop to same Wi-Fi and open short address; tap Join once. Test both Fast and Stable using the same phrase or sharp clap at the same distance and output device. If Fast clicks, switch to Stable; report buffering/rebuffer metrics and whether wired/built-in or Bluetooth output. To quantify delay use a separate recording of source and playback with no microphone feedback; queue metrics alone do not measure physical latency. Confirm audio still stable on interruption/lock and guide End.
