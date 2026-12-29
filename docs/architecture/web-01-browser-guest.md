# WEB-01 — local receive-only browser pilot

The guide Flutter app serves the existing /room invitation on its private IPv4 listener. The QR fragment is an invitation token, not part of HTTP navigation. The script reads it once and removes it from the address bar; reopen the original link after refreshing. No cloud, external assets, browser capture or guest app installation. WebRTC offer/answer and membership use the existing room authority and non-trickle ICE (no configured STUN/TURN). The browser never requests microphone/camera/location; it answers exactly one receive-only audio transceiver and mutes playback until the authenticated status and local connection agree.

HTTP signaling is unencrypted: trusted test Wi-Fi only. Exact Host and Origin checks, no cross-origin API, no stored credentials, no-cache headers, restrictive page CSP and permission policy. These do not provide production authentication or protect against an active attacker on the LAN. Guest departure is best effort on tab close; existing server lease expires unreachable members.

## Field test (not executed)

1. Install the new Android debug pilot on the guide phone. Connect the phone and laptop to the same trusted Wi-Fi. Disable mobile data; later disable the Wi-Fi router WAN separately. Avoid real traveler data.
2. Guide studio → leave Experimental Android PCM program OFF → Find local Wi-Fi address (select the listed private address if necessary) → Start guide microphone; explicitly allow the microphone.
3. Copy guest link and transfer it to laptop Chrome, including the #fragment. No guest app required. Tap Join & listen. If autoplay is blocked, tap Play audio. A connected label does not establish audible sound.
4. Speak with the laptop volume low or headphones connected. Test local mute/resume, guide mute/unmute, leave/rejoin and end room. Test invalid invitation and report browser/network errors; record actual delay if possible.
5. Repeat with WAN unavailable while keeping LAN alive. Hotspot isolation, browser ICE/mDNS candidate interoperability, Safari/Android Chrome, screen-lock, scale and mixed program remain open. PCM rooms reject browser pages. Browser audio is mic-only in this pilot; maps, camera, music, questions and production HTTPS are separate gates.

## Android stability follow-up

Voice-only director mode offers "Keep microphone active in other apps". Explicit Start starts a microphone-type Android foreground service after microphone permission and with notifications enabled. The service is not a separate capture engine; the existing Dart server and WebRTC microphone remain alive in the app process. Notification End tour requests Dart room teardown; detach/service loss is terminal. Guest, PCM and non-service room behavior is unchanged. External picker results wait briefly for a foreground resume, require the same original room and never publish while backgrounded. Background camera/location/route sharing are still stopped and require fresh user actions. Test Telegram switching, system PNG picker, notification End tour and audible continuity on the actual device. No guarantee about OS process killing, screen-lock or long-running battery behavior.
