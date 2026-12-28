/// Embedded, same-origin, receive-only LAN client. No fetched assets, storage,
/// third-party scripts or browser capture permissions.
const webGuestHtml = r'''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Tour Experience Studio · Listen</title>
<link rel="stylesheet" href="/room.css">
<script src="/room.js" defer></script>
</head>
<body>
<main>
  <header><span class="mark" aria-hidden="true">TES</span><span>Tour Experience Studio</span></header>
  <section class="panel">
    <div class="eyebrow">LOCAL TOUR</div>
    <h1>Listen to your guide</h1>
    <p>Stay on the guide’s Wi-Fi. No app, account or internet is needed for this local pilot.</p>
    <div class="status" role="status" aria-live="polite" id="status">Checking invitation…</div>
    <button type="button" id="join" disabled>Join &amp; listen</button>
    <button type="button" id="play" hidden>Play audio</button>
    <div class="controls">
      <button type="button" id="mute" hidden>Mute my audio</button>
      <button type="button" id="leave" hidden>Leave tour</button>
    </div>
    <audio id="audio" playsinline></audio>
  </section>
  <footer>Trusted Wi-Fi pilot · Voice only · Keep this page open</footer>
</main>
</body>
</html>
''';

const webGuestCss = r'''
:root{color-scheme:light dark;font:16px/1.55 system-ui,sans-serif;background:#111c27;color:#ecf4fa}
*{box-sizing:border-box}
body{margin:0;min-height:100vh;display:grid;place-items:center;padding:24px}
main{width:min(100%,440px)}
header{display:flex;gap:12px;align-items:center;margin-bottom:28px;font-size:15px;font-weight:650}
.mark{display:grid;place-items:center;background:#56dcb5;color:#112b29;border-radius:12px;width:48px;height:48px;font-weight:850;letter-spacing:-1px}
.panel{background:#1a2936;border:1px solid #34485a;padding:28px;border-radius:24px}
.eyebrow{font-size:11px;letter-spacing:2px;font-weight:700;color:#8de6cb}
h1{font-size:clamp(26px,6vw,34px);line-height:1.13;margin:12px 0}
p,footer{color:#bed0db;font-size:14px}
.status{margin:24px 0 18px;background:#12212e;border-radius:12px;padding:14px;min-height:62px;display:flex;align-items:center}
button{border:0;border-radius:12px;font:inherit;font-weight:700;width:100%;min-height:48px;padding:12px 14px;cursor:pointer}
button[hidden]{display:none}
button:focus-visible{outline:3px solid #f8cf71;outline-offset:3px}
button:disabled{opacity:.48;cursor:default}
#join,#play{background:#56dcb5;color:#112b29}
.controls{display:flex;gap:10px;margin-top:10px}
.controls button{background:#334a5b;color:#f5f8fa;flex:1;font-size:14px}
footer{text-align:center;margin-top:20px;font-size:12px}
''';

const webGuestJs = r'''
(() => {
  'use strict';
  const el = id => document.getElementById(id);
  const audio = el('audio'), join = el('join'), play = el('play');
  const mute = el('mute'), leave = el('leave'), status = el('status');
  const isToken = value => typeof value === 'string' && /^[a-f0-9]{32}$/.test(value);
  const invitation = location.hash.slice(1);
  // Keep the invitation in this document's memory only.
  try { history.replaceState(null, '', '/room'); } catch (_) {}
  let active = null;
  const say = message => { status.textContent = message; };
  const allowed = isToken(invitation) && typeof RTCPeerConnection === 'function';
  join.disabled = !allowed;
  say(!isToken(invitation) ? 'Open the full invitation link from your guide.' :
    !allowed ? 'This browser does not support WebRTC. Try Chrome or Safari.' :
    'Ready. Tap Join & listen to connect.');

  // All URLs are fixed relative paths. No cookies, redirects, external fetches
  // or persistence. Never show SDP, credentials or raw server errors.
  async function request(path, token, method, body, timeout = 6000, keepalive = false) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeout);
    const headers = {Authorization: 'Bearer ' + token};
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    try {
      const response = await fetch(path, {method, headers, credentials: 'omit',
        cache: 'no-store', redirect: 'error', signal: controller.signal, keepalive,
        ...(body === undefined ? {} : {body: JSON.stringify(body)})});
      if (!response.ok) {
        const error = new Error('request_rejected');
        error.code = response.status;
        throw error;
      }
      return await response.json();
    } finally { clearTimeout(timer); }
  }
  function memberPath(s, action) { return '/v1/members/' + s.memberId + '/' + action; }
  function release(s) {
    if (s.memberId && s.token && !s.released) {
      s.released = true;
      request(memberPath(s, 'leave'), s.token, 'POST', undefined, 5000, true).catch(() => {});
    }
  }
  function stop(s, message) {
    if (active !== s) return;
    active = null;
    clearTimeout(s.poll);
    clearTimeout(s.deadline);
    if (s.peer) {
      s.peer.ontrack = null;
      s.peer.onconnectionstatechange = null;
      s.peer.oniceconnectionstatechange = null;
      s.peer.close();
    }
    audio.muted = true;
    audio.pause();
    audio.srcObject = null;
    release(s);
    join.hidden = false;
    join.disabled = !allowed;
    mute.hidden = leave.hidden = play.hidden = true;
    say(message);
  }
  function connected(peer) {
    return peer.connectionState === 'connected' ||
      (peer.connectionState === undefined && ['connected','completed'].includes(peer.iceConnectionState));
  }
  function armDeadline(s) {
    if (s.deadline == null) s.deadline = setTimeout(
      () => stop(s, 'Connection timed out. Check shared Wi-Fi and join again.'), 20000);
  }
  function connectionChanged(s) {
    if (active !== s) return;
    const peer = s.peer;
    if (['failed','closed'].includes(peer.connectionState) ||
        ['failed','closed'].includes(peer.iceConnectionState)) {
      stop(s, 'Connection lost. Check Wi-Fi and join again.');
    } else if (!connected(peer)) {
      audio.muted = true;
      play.hidden = true;
      if (s.authorized) {
        s.authorized = false;
        armDeadline(s);
        say('Connection interrupted. Waiting for the guide…');
      }
    }
  }
  function tryPlay(s) {
    if (active !== s || !s.authorized || !audio.srcObject) return;
    Promise.resolve(audio.play()).then(() => {
      if (active === s) play.hidden = true;
    }).catch(() => {
      if (active === s && s.authorized) play.hidden = false;
    });
  }
  async function heartbeat(s) {
    if (active !== s) return;
    try {
      const result = await request(memberPath(s, 'status'), s.token, 'GET');
      if (active !== s) return;
      if (result.sessionId !== s.sessionId || typeof result.answered !== 'boolean' ||
          typeof result.hostMuted !== 'boolean') throw new Error('invalid_status');
      s.failures = 0;
      const wasAuthorized = s.authorized;
      s.authorized = result.answered && result.connection === 'connected' && connected(s.peer);
      audio.muted = !s.authorized || s.localMuted || result.hostMuted;
      mute.hidden = !s.authorized;
      if (s.authorized) {
        clearTimeout(s.deadline);
        s.deadline = null;
        say(result.hostMuted ? 'The guide has muted the microphone.' :
          s.localMuted ? 'Your audio is muted.' : 'Connected · guide audio enabled.');
        if (!wasAuthorized) tryPlay(s);
      } else {
        play.hidden = true;
        say('Connecting to the guide…');
        armDeadline(s);
      }
    } catch (error) {
      if (active !== s) return;
      s.authorized = false;
      armDeadline(s);
      audio.muted = true;
      play.hidden = mute.hidden = true;
      if ([401,403,404,410].includes(error.code) || ++s.failures >= 2) {
        stop(s, 'Tour ended or connection lost. Join again if the guide is live.');
        return;
      }
      say('Connection interrupted. Checking the room…');
    }
    if (active === s) s.poll = setTimeout(() => heartbeat(s), 2000);
  }
  function gather(peer) {
    return new Promise((resolve, reject) => {
      let timer;
      const finish = error => {
        clearTimeout(timer);
        peer.removeEventListener('icegatheringstatechange', check);
        if (error) reject(error); else resolve();
      };
      const check = () => { if (peer.iceGatheringState === 'complete') finish(); };
      timer = setTimeout(() => finish(new Error('ice_timeout')), 15000);
      peer.addEventListener('icegatheringstatechange', check);
      check();
    });
  }
  function receiveOnly(sdp) {
    const media = sdp.split(/\r?\n(?=m=)/).slice(1).filter(section => !/^m=\S+ 0(?: |\/)/.test(section));
    return media.length === 1 && /^m=audio /.test(media[0]) &&
      /(?:^|\r?\n)a=recvonly(?:\r?\n|$)/.test(media[0]) &&
      !/(?:^|\r?\n)a=(?:sendrecv|sendonly)(?:\r?\n|$)/.test(media[0]);
  }
  async function start() {
    if (active || !allowed) return;
    const s = {localMuted:false, failures:0, authorized:false, released:false};
    active = s;
    join.hidden = true;
    leave.hidden = false;
    mute.textContent = 'Mute my audio';
    audio.muted = true;
    say('Joining the guide’s room…');
    try {
      const result = await request('/v1/join', invitation, 'POST',
        {version:1, role:'guest', audioMode:'rtcAudio'}, 28000);
      if (isToken(result.memberId) && isToken(result.memberToken)) {
        s.memberId = result.memberId; s.token = result.memberToken;
      }
      if (active !== s) { release(s); return; }
      if (result.version !== 1 || result.audioMode !== 'rtcAudio' ||
          !isToken(result.sessionId) || !s.memberId || typeof result.offer !== 'string' ||
          result.offer.length > 94000) throw new Error('invalid_offer');
      s.sessionId = result.sessionId;
      const peer = s.peer = new RTCPeerConnection({iceServers:[]});
      peer.onconnectionstatechange = peer.oniceconnectionstatechange = () => connectionChanged(s);
      peer.ontrack = event => {
        if (active !== s) return;
        if (event.track.kind !== 'audio' || audio.srcObject) {
          event.track.enabled = false;
          return;
        }
        audio.srcObject = new MediaStream([event.track]);
        tryPlay(s);
      };
      await peer.setRemoteDescription({type:'offer', sdp:result.offer});
      if (active !== s) return;
      const transceivers = peer.getTransceivers();
      if (transceivers.length !== 1 || transceivers[0].receiver.track.kind !== 'audio' ||
          transceivers[0].sender.track !== null) throw new Error('not_receive_only');
      transceivers[0].direction = 'recvonly';
      await peer.setLocalDescription(await peer.createAnswer());
      await gather(peer);
      if (active !== s) return;
      const answer = peer.localDescription.sdp;
      if (!receiveOnly(answer)) throw new Error('invalid_answer');
      const accepted = await request(memberPath(s, 'answer'), s.token, 'POST', {answer}, 28000);
      if (active !== s) return;
      if (accepted.accepted !== true) throw new Error('answer_rejected');
      armDeadline(s);
      await heartbeat(s);
    } catch (error) {
      stop(s, error.code === 401 ? 'Invitation rejected. Ask your guide for a new link.' :
        error.code === 409 ? 'Room full or answer rejected. Ask your guide.' :
        error.code === 400 ? 'Use a microphone-only room. PCM music mode is not supported yet.' :
        'Could not connect. Check shared Wi-Fi and join again.');
    }
  }
  join.addEventListener('click', start);
  play.addEventListener('click', () => { if (active) tryPlay(active); });
  mute.addEventListener('click', () => {
    if (!active || !active.authorized) return;
    const s = active;
    s.localMuted = !s.localMuted;
    // Always mute immediately; unmuting waits for fresh guide authorization.
    audio.muted = true;
    mute.textContent = s.localMuted ? 'Resume my audio' : 'Mute my audio';
    if (!s.localMuted) tryPlay(s);
  });
  leave.addEventListener('click', () => { if (active) stop(active, 'You left the tour.'); });
  window.addEventListener('pagehide', () => { if (active) stop(active, 'You left the tour.'); });
})();
''';
