# Tour Experience Studio — Public Engineering Master Plan v1.0

Status: implementation baseline. This is the public technical roadmap; private strategy is maintained separately.

## Product contract

A director leads a physical tour through one session. Guests join and listen on their own phones. Approved assistants may contribute video. Optional music scenes are triggered by location suggestions or manually, with director control. Voice remains primary and visual media is optional. No feature is considered released until its acceptance evidence is recorded.

## Architecture hypotheses

- Flutter/Dart for mobile UI and portable domain logic.
- Native platform bridges where microphone, audio DSP, WebRTC source injection, routing or lifecycle need them.
- WebRTC media transport candidate. Local signaling/transport, WAN-free operation, cross-platform hotspot behavior and fan-out capacity must be independently measured.
- Mix microphone and authorized soundtrack once at source for early trials; ensure actual outbound audio contains both. Duck music in response to voice activity, with smooth attack/release, limiter, manual override and immediate silence.
- Separate program video from main narration; approved contributor feed and director selection. Prefer audio if bandwidth falls.
- Scene trigger rule engine with GPS quality, dwell, hysteresis, duplicate suppression, priority and manual confirmation; cached content and manual fallback.
- Versioned local route manifests, authorized assets, SQLite/local files where justified; map-provider abstraction and rights-compatible offline data.
- Online transport and relay/SFU candidates only after local proofs and measured requirements. No paid services authorized.

## Roles and privacy

Director controls the session, music and program; contributor can publish only approved sources; guests subscribe and have local control. Organization/content administration is deferred. Membership and permissions must be enforced by the session authority. Location, recording, microphone and camera require intentional activation and appropriate consent. No collection of raw personal data by default.

## Roadmap and acceptance gates

| Phase | Tasks |
|---|---|
| P00 Foundation | T01 repository and public-safe plan; T02 contracts/ADR; T03 minimal source and checks; T04 local concept |
| P01 Feasibility | T01 mic capture / playback; T02 LAN voice with internet disabled; T03 outbound mic + media mix; T04 measured device/scale decision |
| P02 Audio session | T01 join/leave; T02 voice/mute/status; T03 authorization; T04 interruption/reconnect |
| P03 Audio studio | T01 authorized assets; T02 mixing/gain/fades; T03 ducking and limiter; T04 controls and diagnostics |
| P04 Scene engine | T01 deterministic rules; T02 location adapter; T03 route map/offline fallback; T04 approval and cue integration |
| P05 Route preparation | T01 draft scene editor; T02 versioned manifests/cache; T03 guest context; T04 synthetic demonstration route |
| P06 Visual studio | T01 contributor invite/preview; T02 selected assistant video; T03 adaptive video/audio priority; T04 approved still media and switching |
| P07 Coordination | T01 gathering points/announcements; T02 optional location with revoke; T03 moderated questions; T04 localization/accessibility |
| P08 Online transport | T01 online authority; T02 topology and cost comparison; T03 chosen transport; T04 load/reconnect evidence |
| P09 Pilot hardening | T01 preflight; T02 latency/resource/capacity measurements; T03 controlled route scenario; T04 defect fixes and regression checks |
| P10 Beta readiness | T01 privacy/rights; T02 performance and applicable store readiness; T03 diagnostics/support/rollback; T04 owner-authorized package |
| P11 Conditional expansion | T01 organization tools; T02 advanced media; T03 captions/localization; T04 validated integrations |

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

CORE-01 pinned route/room and real PCM program core; CORE-02 opt-in Android typed PCM data-only program source; CORE-03 bounded flow/recovery; CORE-04 role entry, route preflight and disposable Android runner source stage. These are source gates only. The default remains mic-only and PCM is a two-listener experiment. An explicit owner-authorized Android debug test package is required for physical proof; neither source CI nor operator observations authorize it. iOS, online mixed media, street/offline map, scale, localization and production security/store gates remain separate. See the [CORE-04 field plan](docs/architecture/core-integration-04.md).
