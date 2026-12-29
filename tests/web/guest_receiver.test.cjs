const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.resolve(__dirname,
  '../../apps/mobile/lib/session/web_guest_page.dart'), 'utf8').split("const webGuestJs = r'''")[1].split("''';")[0];
const id = c => c.repeat(32);
const invite = id('a'), memberId = id('b'), token = id('c'), sessionId = id('d');

function harness({hash = '#' + invite, denyJoin = false, deferJoin = false, badAnswer = false, failRelease = 0, pin = '', initialState = 'connected'} = {}) {
  const calls = [], elements = {}, timers = new Map();
  let n = 0, settle, peer, historyPath;
  for (const name of ['audio','join','play','mute','leave','status','diagnostics','metrics','pin','pinLabel']) {
    elements[name] = {hidden:false, listeners:{}, muted:true, srcObject:null, value:name==='pin' ? pin : '',
      addEventListener(type, cb) { this.listeners[type] = cb; },
      play() { return Promise.resolve(); }, pause() {}};
  }
  class Peer {
    constructor(config) {
      assert.equal(config.iceServers.length, 0);
      this.iceGatheringState = 'complete';
      this.connectionState = initialState;
      this.iceConnectionState = initialState;
      peer = this;
      this.track = {kind:'audio'};
      this.transceiver = {receiver:{track:this.track}, sender:{track:null}};
    }
    async setRemoteDescription(offer) {
      assert.equal(offer.type, 'offer');
      this.ontrack({track:this.track});
    }
    getTransceivers() { return [this.transceiver]; }
    async createAnswer() {
      assert.equal(this.transceiver.direction,'recvonly');
      return {type:'answer',sdp:'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=' +
        (badAnswer ? 'sendrecv' : 'recvonly') + '\r\n'};
    }
    async setLocalDescription(answer) { this.localDescription = answer; }
    addEventListener() {}
    removeEventListener() {}
    async getStats() {return new Map([['audio',{type:'inbound-rtp',kind:'audio',packetsReceived:123,packetsLost:2,jitter:0.003}]]);}
    close() { this.closed = true; }
  }
  const joined = {version:1,audioMode:'rtcAudio',memberId,memberToken:token,sessionId,offer:'synthetic'};
  const reply = (data,status=200) => ({ok:status===200,status,json:async()=>data});
  const window = {addEventListener() {}};
  vm.runInNewContext(source, {
    document:{getElementById:id=>elements[id]}, window, history:{replaceState(a,b,p){historyPath=p;}},
    location:{hash}, RTCPeerConnection:Peer, MediaStream:class {constructor(tracks){this.tracks=tracks;}},
    AbortController, setTimeout(fn,ms){timers.set(++n,{fn,ms});return n;}, clearTimeout(i){timers.delete(i);},
    fetch:async (url,opts) => {
      calls.push({url,opts});
      assert.ok(url.startsWith('/v1/'));
      assert.equal(opts.credentials,'omit');
      assert.equal(opts.redirect,'error');
      if (url === '/v1/join') {
        assert.equal(opts.headers.Authorization,'Bearer '+(hash ? invite : elements.pin.value));
        assert.deepEqual(JSON.parse(opts.body),{version:1,role:'guest',audioMode:'rtcAudio',browser:true});
        if (denyJoin) return reply({},401);
        if (deferJoin) return new Promise(resolve=>{settle=()=>resolve(reply(joined));});
        return reply(joined);
      }
      assert.equal(opts.headers.Authorization,'Bearer '+token);
      assert.ok(url.startsWith('/v1/members/'+memberId+'/'));
      if (url.endsWith('/answer')) {
        assert.match(JSON.parse(opts.body).answer,/a=recvonly/);
        return reply({accepted:true});
      }
      if (url.endsWith('/status')) return reply({sessionId,answered:true,connection:'connected',hostMuted:false});
      if (url.endsWith('/leave')) {if (failRelease > 0) {failRelease--; throw Error('offline');} return reply({left:true});}
      throw Error('unexpected request');
    }
  });
  return {elements,calls,timers,get peer(){return peer;},get historyPath(){return historyPath;},finishJoin(){settle();},
    async runTimer(ms) {
      const entry=[...timers.entries()].find(([,timer])=>timer.ms===ms);
      assert.ok(entry, 'missing timer '+ms);
      timers.delete(entry[0]);
      await entry[1].fn();
    }};
}

test('join receives only audio, waits for authority, local mute and leave clean up', async()=>{
  const h = harness();
  assert.equal(h.historyPath,'/');
  assert.equal(h.calls.length,0);
  await h.elements.join.listeners.click();
  assert.equal(h.calls.length,3);
  assert.equal(h.elements.audio.muted,false);
  assert.match(h.elements.status.textContent,/Connected/);
  h.elements.mute.listeners.click();
  assert.equal(h.elements.audio.muted,true);
  h.elements.leave.listeners.click();
  assert.equal(h.peer.closed,true);
  assert.equal(h.elements.audio.srcObject,null);
  assert.equal(h.calls.at(-1).url,'/v1/members/'+memberId+'/leave');
  await new Promise(setImmediate); // best-effort leave request settles
  assert.equal(h.timers.size,0);
});

test('missing or rejected invitation cannot listen',async()=>{
  const missing=harness({hash:''});
  await missing.elements.join.listeners.click();
  assert.equal(missing.calls.length,0);
  assert.equal(missing.elements.join.disabled,true);
  const denied=harness({denyJoin:true});
  await denied.elements.join.listeners.click();
  assert.match(denied.elements.status.textContent,/Incorrect PIN|expired invitation/);
  assert.equal(denied.elements.audio.muted,true);
  assert.equal(denied.peer,undefined);
});

test('cancel during join releases late membership without opening peer',async()=>{
  const h=harness({deferJoin:true});
  const start=h.elements.join.listeners.click();
  h.elements.leave.listeners.click();
  h.finishJoin();
  await start;
  assert.equal(h.peer,undefined);
  assert.equal(h.calls.at(-1).url,'/v1/members/'+memberId+'/leave');
});

test('unsafe SDP answer is never submitted',async()=>{
  const h=harness({badAnswer:true});
  await h.elements.join.listeners.click();
  assert.equal(h.calls.some(call=>call.url.endsWith('/answer')),false);
  assert.equal(h.peer.closed,true);
  assert.equal(h.elements.audio.muted,true);
});

test('connection recovery retires prior membership before rejoin, preserves local mute', async()=>{
  const h=harness();
  await h.elements.join.listeners.click();
  await new Promise(setImmediate);
  assert.match(h.elements.metrics.textContent,/Received: 123/);
  h.elements.mute.listeners.click();
  const prior=h.peer;
  prior.connectionState='failed';
  prior.onconnectionstatechange();
  assert.equal(prior.closed,true);
  assert.equal(h.elements.audio.muted,true);
  assert.match(h.elements.status.textContent,/reconnecting/);
  await h.runTimer(2000);
  assert.notEqual(h.peer,prior);
  assert.equal(h.calls[3].url,'/v1/members/'+memberId+'/leave');
  assert.equal(h.calls[4].url,'/v1/join');
  assert.equal(h.elements.audio.muted,true);
  h.elements.leave.listeners.click();
});

test('unreachable old member does not consume another slot; cancel aborts recovery', async()=>{
  const h=harness({failRelease:1});
  await h.elements.join.listeners.click();
  h.peer.connectionState='failed';
  h.peer.onconnectionstatechange();
  await h.runTimer(2000);
  assert.equal(h.calls.filter(c=>c.url==='/v1/join').length,1);
  assert.match(h.elements.status.textContent,/2\/2/);
  h.elements.leave.listeners.click();
  await new Promise(setImmediate);
  assert.equal(h.timers.size,0);
  assert.equal(h.calls.filter(c=>c.url==='/v1/join').length,1);
});

test('manual short address requires a valid PIN and joins without the full URL',async()=>{
  const h=harness({hash:''});
  assert.equal(h.elements.join.disabled,true);
  assert.equal(h.elements.pinLabel.hidden,false);
  h.elements.pin.value='12345';
  h.elements.pin.listeners.input();
  assert.equal(h.elements.join.disabled,true);
  h.elements.pin.value='123456';
  h.elements.pin.listeners.input();
  assert.equal(h.elements.join.disabled,false);
  await h.elements.join.listeners.click();
  assert.equal(h.calls[0].opts.headers.Authorization,'Bearer 123456');
  assert.match(h.elements.status.textContent,/Connected/);
  h.elements.leave.listeners.click();
});
test('initial ICE connection failure retries after retiring known member',async()=>{
  const h=harness({initialState:'checking'});
  await h.elements.join.listeners.click();
  assert.match(h.elements.status.textContent,/browser ICE: checking/);
  await h.runTimer(20000);
  assert.match(h.elements.status.textContent,/reconnecting/);
  await h.runTimer(2000);
  assert.equal(h.calls[3].url,'/v1/members/'+memberId+'/leave');
  assert.equal(h.calls[4].url,'/v1/join');
  h.elements.leave.listeners.click();
});
