# P03 — Live Audio Studio source scope

## Program DSP and control boundary

The real core is native C++: 48 kHz mono processing, independent guide/deck A/deck B/soundtrack gains, frame-counted linear crossfade with retargeting, configurable duck depth, RMS speech detector with open/close hysteresis and hold, independent immediate mute, and a voice-priority peak protector with smooth recovery. The latter is not a broadcast-grade lookahead limiter. Tests use synthetic PCM samples only, not real recorded music.

`studio_pcm_bridge.h` is a C-compatible boundary for a future platform audio-source adapter. It accepts 480 signed PCM16 samples per source (one 10 ms block), returns one program block and actual DSP meters. There is no per-frame allocation, file I/O, or networking. The caller must serialize controls at callback boundaries, supply decoded/resampled audio, and safely queue/preload deck frames. The C API is not itself JNI, Swift, or WebRTC native audio capture.

## Authorized file library

Import requires a declared right to use both the underlying work and the recording for the intended tour/group use. A rights assertion is not independent verification, and no recording is bundled or fetched. The local import copies a bounded file into a caller-specified private root, parses the RIFF chunks, verifies PCM16/48k/mono profile, calculates SHA-256 and creates a versioned manifest; the original file is untouched. File integrity is rechecked before use. Unsupported formats (including MP3 and stereo WAV) are intentionally rejected in this initial profile; a verified decoder/resampler and native file picker are future integration tasks. Test fixtures contain only synthetic PCM.

The 10 ms WAV deck reader is a non-real-time validation/prefetch helper. A native callback must never perform Dart file I/O. Keep actual rights references private and not in Git.

## Flutter controls

The opt-in `TES_ENABLE_AUDIO_STUDIO` screen exposes source-only controls for voice, music, deck gains, mute, duck amount and crossfade duration. The disconnected screen explicitly represents settings, not a live mix. `StudioController` supports a transport-independent ready port and verified deck loading. `UnboundStudioPort` refuses on-air operations; fake ports in unit tests merely verify command logic.

## Critical outbound-source gate

Current WebRTC room sends the guide's normal microphone track. It does NOT send the studio mix. The PCM C boundary is implemented/tested separately; do not play a soundtrack through the phone speaker into the microphone, mislabel local playback as remote music, or assume a Dart plugin automatically accepts PCM injection.

The next technical decision is a **platform-supported custom capture/processing path** that supplies the 10 ms program block to the actual outgoing WebRTC track. A CI script inspects the already-resolved Flutter WebRTC package for native/audio source or processor symbols without extra network queries. Determine whether a real microphone preprocessor/custom audio device, native bridge, or focused fork would be viable. Consider a second local synchronized soundtrack only as a documented fallback after measuring drift/rejoin and licensing; do not change architecture without evidence.

Required physical proof before calling this gate done: one phone speaks, authorized PCM soundtrack is mixed in the real program path, the other phone actually hears both and ducking, mute and crossfade are audible in the outgoing program. Report recorder/earphone routing, latency and resource metrics after the owner authorizes a device test. No APK/AAB/IPA, no recording or production distribution in this phase.

## Tests

Native C++ deterministic crossfade, speech envelope, retargeting, voice priority, mute, finite/clipping protection and C PCM boundary. Dart WAV and rights/integrity validation, deck block reading, control limits, disconnected-mode gating and fake-port commands. Physical media and routing are unverified.

## Capture-path follow-up (Android, source only)

Exact pinned-source inspection via GitHub: [flutter_webrtc v1.8.0 AudioProcessingController](https://github.com/flutter-webrtc/flutter-webrtc/blob/v1.8.0/android/src/main/java/com/cloudwebrtc/webrtc/audio/AudioProcessingController.java) registers capture post-processing separately from render pre-processing; [AudioProcessingAdapter](https://github.com/flutter-webrtc/flutter-webrtc/blob/v1.8.0/android/src/main/java/com/cloudwebrtc/webrtc/audio/AudioProcessingAdapter.java) defines `initialize(rate, channels)`, `reset(rate)`, and `process(bands, frames, ByteBuffer)` callbacks serialized by the adapter. [Plugin](https://github.com/flutter-webrtc/flutter-webrtc/blob/v1.8.0/android/src/main/java/com/cloudwebrtc/webrtc/FlutterWebRTCPlugin.java) exposes its controller after factory initialization. The pinned Android build declares `io.github.webrtc-sdk:android:150.7871.10`; [the release's source identity](https://github.com/webrtc-sdk/android/commit/bb65bd8b5e8289b86cbbb322c9825d682caed918) identifies upstream revision `45da21b2e48019b9b7c4ef158e73aad7cfb7793e`. That exact upstream native buffer implementation was not accessible through the connector. In particular the float/PCM representation, amplitude scale, channel/band layout, writable memory semantics and full-band sample count are **not established**. A matching byte count alone is not proof of encoding. Do not reinterpret or mutate the capture buffer or wire JNI on this evidence.

`native/android/src` now implements a read-only `CaptureProfileProbe` and an explicitly enabled `DirectorCaptureProbeSession` attachment to **capture post-processing only**. It captures only rate/channel/band/frame/remaining-byte/direct/read-only/order/count metadata and does not inspect audio samples, record, log, modify buffer contents/position, request permissions or allocate in the process callback. A bounded control-thread snapshot may return null if a callback races. Future runner ownership must verify director authority, attach once after factory creation and before capture, detach on end/revoke and handle engine disposal. This is not wired to an Android runner. No JNI injection implemented. No proof of actual remote audio. Source host test compiles the resolved plugin's adapter/controller against a signature-only WebRTC factory fixture; verifies attachment, direction, read-only behavior, metadata, reset and close. It is not an AAR/NDK integration build.

Next: locate the exact SDK callback implementation or obtain controlled metadata and an authoritative format contract with the eventual integrated device runner. Without both, leave WebRTC mic-only. Scene domain work can proceed independently.
