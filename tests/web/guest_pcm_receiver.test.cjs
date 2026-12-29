const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname,
  '../../apps/mobile/lib/session/web_guest_pcm.dart'),'utf8').split("const webGuestPcmJs = r'''")[1].split("''';")[0];
const id = c=>c.repeat(32);
const packet=seq=>{const data=new Uint8Array(968);const v=new DataView(data.buffer);
  v.setUint32(0,0x54455331);v.setUint32(4,seq);v.setInt16(8,16384,true);return data;};
function harness({openJoin=false,mode='stable',pin='123456'}={}){
  const elements={},calls=[],scheduled=[],timers=new Map(),streams=[];
  let n=0, context, aborted=false, audioFailure=0, statusFailure=0, now=10000;
  let statusData={sessionId:id('c'),answered:true,connection:'connected',hostMuted:false};
  for(const name of ['join','leave','mute','play','pin','pinLabel','status','diagnostics','metrics','speakerTest','volume','volumeLabel','latencyMode','latencyLabel']){
    elements[name]={hidden:false,listeners:{},value:name==='pin'?pin:name==='volume'?'100':name==='latencyMode'?mode:'',
      addEventListener(type,fn){this.listeners[type]=fn;}};
  }
  class AC{
    constructor(){context=this;this.state='suspended';this.currentTime=1;this.destination={};}
    async resume(){this.state='running';}
    async close(){this.state='closed';}
    createGain(){return {gain:{value:1,setValueAtTime(){},exponentialRampToValueAtTime(){}},connect(){}};}
    createOscillator(){return {frequency:{value:0},connect(){},start(){},stop(){this.onended?.();}};}
    createBuffer(channels,length,rate){assert.equal(channels,1);assert.equal(rate,48000);const data=new Float32Array(length);
      return {data,getChannelData:()=>data};}
    createBufferSource(){return {connect(){},start(t){scheduled.push({t,value:this.buffer.data[0],node:this});},
      stop(){this.stopped=true;}};}
  }
  function makeReader(){
    const queue=[];let waiter,ended=false;
    return {
      send(value){if(ended)return;if(waiter){const w=waiter;waiter=null;w({value,done:false});}else queue.push(value);},
      read(){return ended?Promise.resolve({done:true}):queue.length?Promise.resolve({value:queue.shift(),done:false}):
        new Promise(resolve=>{waiter=resolve;});},
      cancel(){ended=true;queue.length=0;if(waiter){waiter({done:true});waiter=null;}return Promise.resolve();}
    };
  }
  const send=value=>streams.at(-1).send(value);
  const end=()=>streams.at(-1).cancel();
  const reply=data=>({ok:true,json:async()=>data});
  const win={AudioContext:AC,addEventListener(){}};
  vm.runInNewContext(openJoin?source.replace('const openJoin=false;','const openJoin=true;'):source,{document:{getElementById:id=>elements[id]},window:win,
    location:{hash:''},history:{replaceState(){}},AbortController,Date:{now:()=>now},Uint8Array,DataView,Set,Float32Array,
    setTimeout(fn,ms){timers.set(++n,{fn,ms});return n;},clearTimeout(i){timers.delete(i);},
    fetch:async(url,opts)=>{
      calls.push({url,opts});
      if(url==='/v1/join'){
        assert.equal(opts.headers.Authorization,openJoin?undefined:'Bearer 123456');
        assert.equal(JSON.parse(opts.body).audioMode,'pcmProgram');
        return reply({version:1,transport:'httpPcm',memberId:id('a'),memberToken:id('b'),sessionId:id('c')});
      }
      assert.equal(opts.headers.Authorization,'Bearer '+id('b'));
      if(url.endsWith('/audio')){
        if(audioFailure)return {ok:false,status:audioFailure};
        const reader=makeReader();streams.push(reader);
        opts.signal.addEventListener('abort',()=>{aborted=true;void reader.cancel();});
        return {ok:true,body:{getReader:()=>reader}};
      }
      if(url.endsWith('/status'))return statusFailure?{ok:false,status:statusFailure}:reply(statusData);
      if(url.endsWith('/leave'))return reply({left:true});
      throw Error('unexpected');
    }});
  const tick=(ms)=>{const entry=[...timers].find(([,v])=>v.ms===ms);
    assert.ok(entry,'scheduled timer '+ms);timers.delete(entry[0]);now+=ms;entry[1].fn();};
  return {elements,calls,scheduled,send,end,tick,
    setAudioFailure(code){audioFailure=code;},setStatusFailure(code){statusFailure=code;},
    setStatus(value){statusData=value;},hasTimer(ms){return [...timers.values()].some(t=>t.ms===ms);},
    get context(){return context;},get aborted(){return aborted;}};
}
const settle=()=>new Promise(setImmediate);
test('direct PCM uses authenticated HTTP, handles split header/packet, plays only after authority',async()=>{
  const h=harness();
  h.elements.join.listeners.click(); await settle();
  assert.ok(h.calls.some(c=>c.url.endsWith('/audio')));
  h.send(Uint8Array.from([0x54,0x45]));await settle();
  assert.equal(h.scheduled.length,0);
  h.send(Uint8Array.from([0x53,0x50]));await settle();
  assert.ok(h.calls.some(c=>c.url.endsWith('/status')));
  const p=packet(20);h.send(p.subarray(0,100));await settle();assert.equal(h.scheduled.length,0);
  h.send(p.subarray(100));await settle();assert.equal(h.scheduled.length,0);
  for(let i=21;i<43;i++){h.send(packet(i));await settle();}
  h.tick(20);assert.equal(h.scheduled.length,0);
  h.send(packet(43));await settle();h.tick(20);
  assert.ok(h.scheduled.length>=3);
  const count=h.scheduled.length;
  for(let i=1;i<count;i++)assert.ok(Math.abs(h.scheduled[i].t-h.scheduled[i-1].t-0.04)<1e-8);
  assert.equal(h.scheduled[0].value,0.5);
  h.elements.mute.listeners.click();assert.equal(h.scheduled[0].node.stopped,true);
  h.send(packet(44));await settle();h.tick(20);assert.equal(h.scheduled.length,count);
  h.elements.leave.listeners.click();await settle();
  assert.equal(h.aborted,true);assert.equal(h.context.state,'closed');
  assert.ok(h.calls.some(c=>c.url.endsWith('/leave')));
});
test('ordinary TCP bursts are retained, playback contiguous despite uneven arrival',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  h.send(Uint8Array.from([0x54,0x45,0x53,0x50]));await settle();
  const burst=new Uint8Array(968*40);
  for(let i=0;i<40;i++)burst.set(packet(i),968*i);
  h.send(burst);await settle();h.tick(20);
  assert.equal(h.scheduled.length,4);
  h.context.currentTime=1.12;h.tick(20);
  assert.ok(h.scheduled.length>4);
  for(let i=1;i<h.scheduled.length;i++)
    assert.ok(Math.abs(h.scheduled[i].t-h.scheduled[i-1].t-0.04)<1e-8);
  h.tick(1000);await settle();
  assert.match(h.elements.metrics.textContent,/dropped: 0 · missing: 0 · rebuffer: 0/);
  h.elements.leave.listeners.click();await settle();
});
test('short sequence gaps concealed; underrun re-buffers and overflow remains bounded',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  h.send(Uint8Array.from([0x54,0x45,0x53,0x50]));await settle();
  const burst=new Uint8Array(968*24);
  for(let i=0;i<24;i++)burst.set(packet(i<12?i:i+2),968*i);
  h.send(burst);await settle();h.tick(20);
  h.context.currentTime=2;h.tick(20);
  h.tick(1000);await settle();
  assert.match(h.elements.metrics.textContent,/missing: 2 · rebuffer: 1/);
  const huge=new Uint8Array(968*100);
  for(let i=0;i<100;i++)huge.set(packet(26+i),968*i);
  h.send(huge);await settle();h.tick(20);h.tick(1000);await settle();
  assert.match(h.elements.metrics.textContent,/dropped: [1-9][0-9]*/);
  assert.ok(Number(h.elements.metrics.textContent.match(/queue: (\d+) ms/)[1])<=640);
  h.elements.leave.listeners.click();await settle();
});
test('opt-in local test beep works without network or guest audio',async()=>{
  const h=harness();
  assert.equal(h.elements.speakerTest.hidden,false);
  await h.elements.speakerTest.listeners.click();
  assert.equal(h.calls.length,0);
  assert.equal(h.context.state,'closed');
});

const header=Uint8Array.from([0x54,0x45,0x53,0x50]);
const block=first=>{const data=new Uint8Array(24*968);for(let i=0;i<24;i++)data.set(packet(first+i),i*968);return data;};
test('transport loss reopens the same member with identical credentials; mute persists',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  h.send(header);await settle();h.send(block(0));await settle();h.tick(20);
  const before=h.scheduled.length;assert.ok(before>0);
  h.elements.mute.listeners.click();await h.end();await settle();
  assert.match(h.elements.status.textContent,/reconnecting/);
  h.tick(1000);await settle();
  const audio=h.calls.filter(c=>c.url.endsWith('/audio'));
  assert.equal(audio.length,2);assert.equal(audio[0].url,audio[1].url);
  assert.equal(audio[0].opts.headers.Authorization,audio[1].opts.headers.Authorization);
  assert.equal(h.calls.filter(c=>c.url==='/v1/join').length,1);
  assert.equal(h.calls.filter(c=>c.url.endsWith('/leave')).length,0);
  h.send(header);await settle();h.send(block(24));await settle();h.tick(20);
  assert.equal(h.scheduled.length,before);
  h.elements.mute.listeners.click();h.send(block(48));await settle();h.tick(20);
  assert.ok(h.scheduled.length>before);
  h.elements.leave.listeners.click();await settle();
  assert.equal(h.context.state,'closed');
});
test('header timeout retries once, explicit leave cancels recovery',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  h.tick(6000);await settle();assert.match(h.elements.status.textContent,/reconnecting/);
  h.elements.leave.listeners.click();await settle();
  assert.equal(h.hasTimer(1000),false);
  assert.equal(h.calls.filter(c=>c.url.endsWith('/audio')).length,1);
  assert.equal(h.context.state,'closed');
});
test('expired membership does not silently join another session',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  h.send(header);await settle();await h.end();await settle();
  h.setAudioFailure(410);h.tick(1000);await settle();
  assert.match(h.elements.status.textContent,/membership expired/);
  assert.equal(h.calls.filter(c=>c.url==='/v1/join').length,1);
  assert.equal(h.context.state,'closed');
});
test('network retries are bounded without duplicate join',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  await h.end();await settle();h.setAudioFailure(503);
  for(const ms of [1000,2000,4000,5000]){h.tick(ms);await settle();}
  assert.match(h.elements.status.textContent,/Could not reconnect/);
  assert.equal(h.calls.filter(c=>c.url==='/v1/join').length,1);
  assert.equal(h.calls.filter(c=>c.url.endsWith('/audio')).length,5);
  assert.equal(h.context.state,'closed');
});
test('changed session identity fails closed',async()=>{
  const h=harness();h.elements.join.listeners.click();await settle();
  h.setStatus({sessionId:id('d'),answered:true,connection:'connected',hostMuted:false});
  h.send(header);await settle();
  assert.equal(h.context.state,'closed');
  assert.equal(h.calls.filter(c=>c.url==='/v1/join').length,1);
});

test('explicit open LAN room needs no PIN but subsequent requests use member token',async()=>{
  const h=harness({openJoin:true,pin:''});
  assert.equal(h.elements.pinLabel.hidden,true);
  assert.equal(h.elements.join.disabled,false);
  h.elements.join.listeners.click();await settle();
  assert.equal(h.calls[0].opts.headers.Authorization,undefined);
  assert.ok(h.calls.some(c=>c.url.endsWith('/audio') && c.opts.headers.Authorization==='Bearer '+id('b')));
  h.send(header);await settle();h.elements.leave.listeners.click();await settle();
});
test('PIN remains required when guide has not enabled open admission',()=>{
  const h=harness({pin:''});
  assert.equal(h.elements.pinLabel.hidden,false);
  assert.equal(h.elements.join.disabled,true);
});
test('Fast starts from 120 ms, grows after underrun, Stable restores original 240 ms',async()=>{
  const h=harness({mode:'fast'});h.elements.join.listeners.click();await settle();
  h.send(header);await settle();
  const data=new Uint8Array(12*968);
  for(let i=0;i<12;i++)data.set(packet(i),i*968);
  h.send(data);await settle();h.tick(20);
  assert.ok(h.scheduled.length>0);
  assert.ok(Math.abs(h.scheduled[0].t-h.context.currentTime-0.025)<1e-8);
  h.context.currentTime=2;h.tick(20);h.tick(1000);await settle();
  assert.match(h.elements.metrics.textContent,/reserve: 160 ms/);
  h.elements.latencyMode.value='stable';h.elements.latencyMode.listeners.change();
  assert.match(h.elements.metrics.textContent,/reserve: 240 ms/);
  h.elements.leave.listeners.click();await settle();
});
