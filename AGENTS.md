# Engineering operating rules

- Follow MASTER_PLAN.md and docs/TASK_LOG.md. Work in sequential, bounded phases. Keep acceptance evidence tied to task IDs.
- Code first. Do not open/control a browser, automate website interactions, log in to external services, or deploy public previews. Use the connected GitHub integration and terminal checks. Provide local standalone HTML previews when useful.
- Do not browse for routine development unless the owner asks. If a dependency/SDK decision genuinely needs current validation, document it and obtain permission before external research.
- **No routine APK/AAB/IPA builds, signing, store release, or app distribution until the owner requests the final integrated build.** Static analysis and automated logic/integration tests are allowed. A physical media/network verification is never equivalent to a mock: when needed, record the task as awaiting device verification rather than claim success. Request a bounded test artifact only when essential.
- Prefer Flutter/Dart UI and domain logic; use native Kotlin/Swift/C++ bridges only where measured media/platform needs justify them. Avoid speculative dependencies and unnecessary microservices.
- Voice-first operation. Never compromise guide narration for optional music, maps, or video. Reject unauthorized publishers. No implicit camera, microphone, recording, or location tracking.
- Public-safe repository: never commit credentials, personal/traveler data, private commercial plans, signing keys, or unlicensed media. Use synthetic fixtures.
- Keep implementation changes focused. One meaningful gate per phase; test relevant paths and avoid repetitive review loops. Report actual failures and evidence honestly.
- No paid infrastructure/API, public release, or commercial commitment without explicit owner approval.
- A task is done only with required acceptance evidence. Mark unperformed hardware checks as awaiting verification. Record blockers and next actions in the task log.
- Use short task-based branches when needed. Initial foundation may be committed directly to main; preserve unrelated changes, never force-push, and use an expected head when updating refs.
