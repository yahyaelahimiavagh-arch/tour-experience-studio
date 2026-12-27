# P01 feasibility — source-only spike

## Scope and evidence

This is a bounded technical experiment, not a working product release. The opt-in Flutter harness starts a microphone-only WebRTC peer and one local test listener. LAN signaling uses a direct private IPv4 endpoint, single-use answer, an ephemeral invitation token and no external ICE servers. HTTP signaling is not secure against an on-path attacker; use an isolated, trusted test network only. Do not use it with real travelers or publish it as production.

The guest requests no camera/microphone permission. The harness is disabled by default and enabled only via `--dart-define=TES_ENABLE_LAN_SPIKE=true` on a future authorized test runner. The source has not proven phone speaker/earphone output, local ICE negotiation, headset behavior or captive/hotspot isolation. No APK/AAB/IPA was created.

## Candidate test sequence (later authorized)

1. Generate Android and iOS runner projects using the validated Flutter SDK, then explicitly configure microphone permission, local-network access and network security settings for the isolated test. Do not enable broad cleartext traffic in production.
2. Connect two Android test phones to the same known private Wi-Fi, disconnect WAN, and provide the guide's actual private interface address.
3. Guide intentionally starts microphone, obtains invitation, and shares it privately; guest joins. Verify audible voice by a physical listener, not just an onTrack event or RTC connection state.
4. Verify mute/stop, permission rejection, reconnect boundaries, audio routing, phone interruption and WAN independence. Measure end-to-end latency and resource usage; document device models and topology.
5. Only after the one-listener path is verified, plan fan-out tests; the current signaling endpoint rejects a second answer.

## Native mixer experiment

`native/audio/program_mixer.*` implements allocation-free mono float PCM processing, RMS threshold voice detection, configurable ducking, hold/release, immediate soundtrack mute and voice-first peak clamp. A deterministic test uses constant synthetic PCM values, not protected music. Run `sh scripts/test-native-mixer.sh` (temporary native test executable; not an app build). The DSP runs on the host test environment only, not Android/iOS audio hardware.

**Open technical blocker:** this mixer is not yet connected to the WebRTC outbound stream. The Flutter plug-in microphone track is the only currently implemented candidate source. P01-T03 requires a supported native audio injection or custom media source path, platform permissions, actual audio routing and listener verification. Do not claim music transmission or use speaker playback as a substitute for track injection. Evaluate the actual plug-in source/API after dependency resolution and owner-approved verification. Production DSP (VAD quality, echo processing, look-ahead limiter and threading/platform bridges) is deferred to its scoped task.

## Explicitly unverified

- Android or iOS microphone/audio output and OS permission manifests.
- Actual WebRTC connection, audio routing and transfer across two device networks.
- Actual remote mic plus soundtrack audio mixing.
- Phone/hotspot capacity, latency, battery, heat and recovery behavior.
- P2P-versus-relay scale choice.

P01 can advance on source contracts and reproducible host-side tests. The physical gate remains open; no app packaging is authorized.
