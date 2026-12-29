# WEB-02 — local network recovery and multi-listener proof

The guide's invitation is scoped to the active private LAN IP and port, not a cloud address. Open Wi-Fi or hotspot before creating the room. "Find local Wi-Fi address" lists private addresses with interface labels and clears an obsolete selected address when a new list exists. The guide chooses the address actually reachable from guests. The IP must remain stable during the room; switching networks on the **guide** requires a new invitation. QR or explicit Android Share guest link uses the same invitation; only share it with intended listeners.

Browser connection recovery: silence on disconnected/unauthorized, allow transient transport recovery first, then retire old membership before starting a fresh receive-only peer. At most two bounded retries per explicit Join; no automatic rejoin after forbidden/expired authority, different session or unknown failed join response. User Leave cancels retry. A disconnected room that cannot be reached cannot release a slot immediately; the host lease expires it. The browser does not use navigator.onLine as an Internet/WAN test. Stats are optional inbound packet counters and jitter, not audible sound or end-to-end latency. Full invitation must be reopened after page reload; no stored credentials.

## Owner field checklist

1. Install the 0.1.2 debug pilot. Connect Android and laptop to the same trusted Wi-Fi. Guide starts voice room, browser opens full link and taps Join. Confirm actual voice.
2. Turn mobile data off and disconnect the router WAN while keeping Wi-Fi/LAN alive. Verify voice with no external connectivity. Restore after test.
3. End room. Enable the guide phone hotspot (mobile data off if Android allows), connect laptop, detect/select hotspot IPv4, start another voice room and open its new invitation. Test audible audio and link sharing; hotspot isolation/device policy may prevent this.
4. Open another independent browser tab using the original invitation; start each listener separately, use one audible tab/headphones to avoid feedback. Increase from 2 toward 5 only if stable. Guide members should match active tabs; sixth join should be rejected. This is a single-laptop membership test, not a field-capacity result.
5. Disconnect and reconnect laptop Wi-Fi only, leaving guide IP unchanged. Verify muted interruption, reconnect attempts or manual Join again, no extra seat and actual resumed audio. Toggle guide mute, leave, close tab and end room. Inspect browser Connection details; record jitter/lost/received independently of the real sound.
6. Repeat later on Android Chrome and iPhone Safari, with screen lock and app lifecycle behavior; physical scale, long-running battery and true mouth-to-ear latency still require measurement before production.

No cloud infrastructure, paid service, background guest capture, or physical claims from source tests.
