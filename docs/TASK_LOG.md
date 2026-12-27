# Task log

Phase P00 — foundation. Source-only development. No distributable app artifacts.

| Task | Status | Evidence / remaining checks |
|---|---|---|
| P00-T01 | Complete | Public-safe README, master plan and agent policy established; repository visibility deliberately public. |
| P00-T02 | Complete | Initial roles, state model, domain boundaries and ADR register written. |
| P00-T03 | Awaiting SDK verification | Flutter source starter, contract enums, widget/role tests and static CI workflow prepared. Run Flutter analyzer/tests on SDK; platform runner generation is deliberately deferred. |
| P00-T04 | Awaiting owner review | Standalone local-only concept for Director, Contributor and Guest, no claims of working media. Owner can review when convenient. |

Next: P01-T01/P01-T02 technical media and LAN feasibility spikes. Do not claim verified microphone, LAN or playback behavior without real devices. Do not produce a release package.

When new work is completed, append task ID, changed paths, commit SHA, actual checks and unresolved blockers. Avoid endless reviews.

## P01 — feasibility source implementation

| Task | Status | Actual evidence / remaining verification |
|---|---|---|
| P01-T01 | Source implemented; device check pending | Opt-in mic-only capture/stop/mute and receive-track harness; actual device microphone/playback not tested. |
| P01-T02 | Source implemented; device check pending | Single-guest local signaling + WebRTC candidate (no external ICE). Pure signaling tests prepared; real LAN with WAN disabled not verified. |
| P01-T03 | Partial | Native PCM mixer implemented and native unit tests pass. Audio injection into outbound WebRTC track and actual mixed output are not implemented/verified. |
| P01-T04 | Awaiting device evidence | No measured phone latency, capacity, battery, thermal or audio-route claim. See feasibility test sequence. |

P00 CI follow-up: SDK 3.50.4 previously resolved dependencies; analyzer failed on the framework's Material import deprecation. Pin tested SDK and apply narrowly scoped compatibility annotation. Source CI results must still be checked. No distributable app artifacts.
