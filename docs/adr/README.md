# Architecture decision register

| ADR | Status | Decision |
|---|---|---|
| ADR-001 | Accepted for foundation | Flutter UI/domain starter, no platform generators until SDK confirmation. |
| ADR-002 | Proposed / requires P01 | Local WebRTC signaling, real-device network path, source audio mixing and capacity. |
| ADR-003 | Proposed / requires P04 | Map data provider, licensed offline assets and GPS trigger strategy. |
| ADR-004 | Proposed / requires P06 | Assistant video program selection and bandwidth policy. |
| ADR-005 | Proposed / requires P08 | Online media topology, authorization, cost and scaling. |

Acceptance is evidence-based; choosing a library does not establish its actual support for the needed native media pipeline.

### P01 candidate details (not accepted production decisions)

- Use a one-listener WebRTC audio-only spike with explicit private IPv4 bootstrap and no external ICE servers.
- Use an ephemeral local invitation; isolated test LAN only until production authentication/transport protection is designed.
- Keep original native mono PCM mixer separate from WebRTC source injection. Actual injection is the feasibility blocker.
- Do not conclude supported capacity from a loopback signaling unit test. Device/OS results determine the selected topology.
