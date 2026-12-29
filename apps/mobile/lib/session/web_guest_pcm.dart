/// Same-origin authenticated HTTP PCM receiver. No ICE, WebRTC, WebSockets,
/// external scripts, secure-context-only AudioWorklet, or guest capture.
const webGuestPcmJs = r'''
(() => {
  'use strict';
  const el = id => document.getElementById(id);
  const join=el('join'), leave=el('leave'), mute=el('mute'), play=el('play');
  const pin=el('pin'), pinLabel=el('pinLabel'), status=el('status');
  const diagnostics=el('diagnostics'), metrics=el('metrics');
  const speakerTest=el('speakerTest'), volume=el('volume'), volumeLabel=el('volumeLabel');
  const latencyMode=el('latencyMode'), latencyLabel=el('latencyLabel');
  const openJoin=false;
  const AC=window.AudioContext || window.webkitAudioContext;
  const isToken=value=>typeof value==='string' && /^[a-f0-9]{32}$/.test(value);
  const invite=location.hash.slice(1), hasInvite=isToken(invite);
  if(hasInvite) {try{history.replaceState(null,'','/');}catch(_){}}
  let active=null;
  const say=message=>{status.textContent=message;};
  const credential=()=>hasInvite?invite:openJoin?null:pin.value.trim();
  const allowed=()=>!!AC && (hasInvite || openJoin || /^[0-9]{6}$/.test(credential()));
  pinLabel.hidden=hasInvite || openJoin || !AC;
  latencyLabel.hidden=!AC;
  speakerTest.hidden=!AC; volumeLabel.hidden=!AC;
  join.disabled=!allowed();
  pin.addEventListener('input',()=>{if(!active)join.disabled=!allowed();});
  say(!AC?'This browser does not support audio playback. Try Chrome.':
    hasInvite || openJoin?'Ready · tap Join & listen.':'Enter the PIN on your guide’s phone.');

  async function request(path, token, method, body, timeout=6000) {
    const controller=new AbortController();
    const timer=setTimeout(()=>controller.abort(),timeout);
    try {
      const response=await fetch(path,{method,credentials:'omit',cache:'no-store',
        redirect:'error',signal:controller.signal,headers:{
          ...(token===null?{}:{Authorization:'Bearer '+token}),...(body===undefined?{}:{'Content-Type':'application/json'})},
        ...(body===undefined?{}:{body:JSON.stringify(body)})});
      if(!response.ok){const e=new Error('request_rejected');e.code=response.status;throw e;}
      return await response.json();
    }finally{clearTimeout(timer);}
  }
  const memberPath=(s,action)=>'/v1/members/'+s.memberId+'/'+action;
  function release(s){
    if(s.memberId && s.token && !s.released){s.released=true;
      void request(memberPath(s,'leave'),s.token,'POST').catch(()=>{});
    }
  }
  function resetAudio(s){
    for(const node of s.nodes){try{node.stop();}catch(_){}}
    s.nodes.clear(); s.nextTime=0; s.queue.length=0; s.lastSeq=null; s.lastSample=0;
  }
  function stop(s,message){
    if(active!==s)return;
    active=null; s.authorized=false;
    ++s.generation;
    clearTimeout(s.poll); clearTimeout(s.openTimer); clearTimeout(s.pumpTimer); clearTimeout(s.retryTimer);
    s.controller?.abort(); resetAudio(s);
    if(s.context)void s.context.close().catch(()=>{});
    release(s);
    join.hidden=false;join.disabled=!allowed();join.textContent='Join again';
    pinLabel.hidden=hasInvite || openJoin;leave.hidden=mute.hidden=play.hidden=diagnostics.hidden=true;
    say(message);
  }
  // Retain the field-tested 40 ms contiguous playback blocks. Fast mode starts
  // with a smaller reserve and grows after underruns; Stable restores WEB-07.
  const blockFrames=4;
  const fastMode=()=>latencyMode.value!=='stable';
  function configureLatency(s){
    s.fast=fastMode();s.reserveFrames=s.fast?12:24;
  }
  function increaseReserve(s){
    if(s.fast)s.reserveFrames=Math.min(24,s.reserveFrames+4);
  }
  const queueLimit=s=>s.fast?Math.min(44,s.reserveFrames+20):64;
  const horizon=s=>s.fast?0.10+(s.reserveFrames-12)*0.005:0.18;
  function enqueue(s,frame){
    const view=new DataView(frame.buffer,frame.byteOffset,frame.byteLength);
    const samples=new Float32Array(480);
    let peak=0;
    for(let i=0;i<480;i++){
      const v=view.getInt16(8+i*2,true);peak=Math.max(peak,Math.abs(v));samples[i]=v/32768;
    }
    s.peak=Math.max(s.peak,peak);
    if(active!==s || !s.authorized || s.localMuted || s.hostMuted ||
       s.context.state!=='running')return;
    const seq=view.getUint32(4);
    if(s.lastSeq!==null){
      const delta=(seq-s.lastSeq)>>>0;
      if(delta===0 || delta>=0x80000000){s.dropped++;return;}
      const gap=delta-1;
      s.missing+=gap;
      if(gap>5){s.dropped+=s.queue.length;resetAudio(s);s.rebuffers++;increaseReserve(s);}
      else if(gap){
        // Short lost blocks: interpolate smoothly toward the next block, instead
        // of hard jumps or compressing away the missing time.
        const total=gap*480;
        for(let j=0;j<gap;j++){
          const fill=new Float32Array(480);
          for(let i=0;i<480;i++){
            const t=(j*480+i+1)/(total+1);
            fill[i]=s.lastSample*(1-t)+samples[0]*t;
          }
          s.queue.push(fill);
        }
      }
    }
    s.lastSeq=seq;s.lastSample=samples[479];s.queue.push(samples);
    if(s.queue.length>queueLimit(s)){
      // Retire stale history rather than build seconds of lag.
      const excess=s.queue.length-s.reserveFrames;
      s.queue.splice(0,excess);s.dropped+=excess;
    }
  }
  function pump(s){
    if(active!==s)return;
    s.pumpTimer=setTimeout(()=>pump(s),20);
    if(!s.authorized || s.localMuted || s.hostMuted || s.context.state!=='running'){
      if(s.queue.length || s.nextTime)resetAudio(s);
      return;
    }
    const now=s.context.currentTime;
    if(s.nextTime && s.nextTime<now+0.005){
      // A real underrun: rebuild the reserve rather than repeatedly starting
      // individual short, clicking buffers after each packet arrival.
      s.nextTime=0;s.rebuffers++;increaseReserve(s);
    }
    if(!s.nextTime){
      if(s.queue.length<s.reserveFrames)return;
      s.nextTime=now+(s.fast?0.025:0.040);
    }
    while(s.queue.length>=blockFrames && s.nextTime<now+horizon(s)){
      const buffer=s.context.createBuffer(1,480*blockFrames,48000);
      const channel=buffer.getChannelData(0);
      for(let i=0;i<blockFrames;i++)channel.set(s.queue.shift(),i*480);
      const node=s.context.createBufferSource();
      node.buffer=buffer;node.connect(s.gain);
      s.nodes.add(node);node.onended=()=>s.nodes.delete(node);
      node.start(s.nextTime);s.nextTime+=0.040;s.scheduled+=blockFrames;
    }
  }
  function consume(s,chunk){
    // TCP can split or combine arbitrary packet boundaries.
    const bytes=new Uint8Array(s.pending.length+chunk.length);
    bytes.set(s.pending);bytes.set(chunk,s.pending.length);
    let at=0;
    if(!s.header){
      if(bytes.length<4){s.pending=bytes;return;}
      if(new DataView(bytes.buffer).getUint32(0)!==0x54455350)throw Error('invalid_stream');
      s.header=true;s.lastFrame=Date.now();at=4;
    }
    const frames=Math.floor((bytes.length-at)/968);
    for(let i=0;i<frames;i++){
      const frame=bytes.subarray(at,at+968), view=new DataView(frame.buffer,frame.byteOffset,968);
      if(view.getUint32(0)!==0x54455331)throw Error('invalid_packet');
      s.received++;s.lastFrame=Date.now();
      enqueue(s,frame);
      at+=968;
    }
    s.pending=bytes.slice(at);
  }
  const current=(s,generation)=>active===s && s.generation===generation;
  const terminal=e=>[401,403,404,410].includes(e.code) ||
    ['invalid_stream','invalid_packet','invalid_status'].includes(e.message);
  const recoveryDelays=[1000,2000,4000,5000];
  function updateMetrics(s){
    metrics.textContent='Direct TCP · PCM packets: '+s.received+' · scheduled: '+s.scheduled+
      ' · signal peak: '+s.peak+'/32768 · dropped: '+s.dropped+' · missing: '+s.missing+
      ' · rebuffer: '+s.rebuffers+' · queue: '+(s.queue.length*10)+' ms · output: '+s.context.state+
      ' · reconnects: '+s.reconnects+' · reserve: '+(s.reserveFrames*10)+' ms'+
      ' · buffered audio: '+Math.round(s.queue.length*10+Math.max(0,s.nextTime-s.context.currentTime)*1000)+' ms';
  }
  function recover(s,generation,error){
    if(!current(s,generation))return;
    if(terminal(error)){
      stop(s,'Tour ended or membership expired. Ask your guide for the current invitation.');return;
    }
    // Only the authenticated audio response is reopened. Never automatically
    // join a different room, allocate a second slot, or replay queued audio.
    ++s.generation;
    clearTimeout(s.poll);clearTimeout(s.openTimer);clearTimeout(s.retryTimer);
    s.controller?.abort();
    s.authorized=false;s.header=false;s.pending=new Uint8Array(0);
    s.connectedSince=null;s.failures=0;resetAudio(s);
    if(s.retryCount>=recoveryDelays.length){
      stop(s,'Could not reconnect. Check the guide’s Wi-Fi and join again.');return;
    }
    const delay=recoveryDelays[s.retryCount++];
    s.reconnects++;mute.hidden=false;diagnostics.hidden=false;play.hidden=true;
    updateMetrics(s);
    say('Connection interrupted · reconnecting ('+s.retryCount+'/'+recoveryDelays.length+')…');
    s.retryTimer=setTimeout(()=>{if(active===s)void readStream(s);},delay);
  }
  async function heartbeat(s,generation){
    if(!current(s,generation))return;
    try{
      const r=await request(memberPath(s,'status'),s.token,'GET',undefined,4000);
      if(!current(s,generation))return;
      if(r.sessionId!==s.sessionId || typeof r.hostMuted!=='boolean')throw Error('invalid_status');
      s.failures=0;
      const wasMuted=s.hostMuted;
      s.hostMuted=r.hostMuted;
      if(wasMuted && !s.hostMuted)s.lastFrame=Date.now();
      const allowed=r.answered===true && r.connection==='connected' && s.header;
      if(!allowed || s.hostMuted)resetAudio(s);
      s.authorized=allowed;
      mute.hidden=false; diagnostics.hidden=false;
      play.hidden=!allowed || s.context.state==='running';
      updateMetrics(s);s.peak=0;
      if(allowed){
        if(!s.hostMuted && Date.now()-s.lastFrame>6000){
          recover(s,generation,Error('audio_stalled'));return;
        }
        if(s.connectedSince===null)s.connectedSince=Date.now();
        // Only a sustained verified stream restores the retry budget.
        if(Date.now()-s.connectedSince>=10000)s.retryCount=0;
        say(s.hostMuted?'The guide has muted the microphone.':s.localMuted?'Your audio is muted.':
          s.context.state!=='running'?'Connected · tap Play audio.':
          s.nextTime?'Connected · direct hotspot audio.':'Connected · buffering microphone audio…');
      }else{
        s.connectedSince=null;
        if(Date.now()-s.openedAt>6000){recover(s,generation,Error('stream_not_ready'));return;}
        say('Opening direct audio stream…');
      }
    }catch(e){
      if(!current(s,generation))return;
      s.authorized=false;s.connectedSince=null;resetAudio(s);
      if(terminal(e)||++s.failures>=2){recover(s,generation,e);return;}
      say('Checking the guide’s local connection…');
    }
    if(current(s,generation))s.poll=setTimeout(()=>heartbeat(s,generation),1000);
  }
  async function readStream(s){
    if(active!==s)return;
    const generation=++s.generation;
    const controller=new AbortController();
    s.controller=controller;s.header=false;s.pending=new Uint8Array(0);
    s.openedAt=Date.now();s.connectedSince=null;s.failures=0;
    let reader;
    // Keep deadline active until the binary stream header is validated, not
    // merely until HTTP response headers arrive.
    s.openTimer=setTimeout(()=>recover(s,generation,Error('stream_timeout')),6000);
    try{
      const r=await fetch(memberPath(s,'audio'),{method:'GET',headers:{Authorization:'Bearer '+s.token},
        credentials:'omit',cache:'no-store',redirect:'error',signal:controller.signal});
      if(!current(s,generation))return;
      if(!r.ok || !r.body){const e=Error('stream_unavailable');e.code=r.status;throw e;}
      reader=r.body.getReader();
      while(current(s,generation)){
        const {value,done}=await reader.read();
        if(!current(s,generation))break;
        if(done)throw Error('stream_ended');
        const hadHeader=s.header;
        consume(s,value);
        if(s.header && !hadHeader){clearTimeout(s.openTimer);void heartbeat(s,generation);}
      }
    }catch(e){
      if(current(s,generation))recover(s,generation,e);
    }finally{
      try{await reader?.cancel();}catch(_){}
    }
  }
  async function start(){
    if(active||!allowed())return;
    // Start Web Audio from the actual click, before asynchronous signaling.
    let context;
    try {context=new AC({latencyHint:'interactive'});void context.resume().catch(()=>{});}
    catch(_){say('Browser audio could not start. Try Chrome.');return;}
    const gain=context.createGain();gain.gain.value=Number(volume.value)/100;gain.connect(context.destination);
    const s={context,gain,nodes:new Set(),pending:new Uint8Array(0),nextTime:0,
      queue:[],lastSeq:null,lastSample:0,peak:0,scheduled:0,missing:0,rebuffers:0,
      header:false,authorized:false,hostMuted:false,localMuted:false,received:0,
      dropped:0,failures:0,lastFrame:Date.now(),generation:0,retryCount:0,reconnects:0,connectedSince:null};
    configureLatency(s);active=s;pump(s);join.hidden=pinLabel.hidden=true;leave.hidden=false;
    mute.textContent='Mute my audio';
    say('Joining guide · direct hotspot mode…');
    try{
      const r=await request('/v1/join',credential(),'POST',
        {version:1,role:'guest',audioMode:'pcmProgram',browser:true});
      if(isToken(r.memberId)&&isToken(r.memberToken)){s.memberId=r.memberId;s.token=r.memberToken;}
      if(active!==s){release(s);return;}
      if(r.version!==1||r.transport!=='httpPcm'||!isToken(r.sessionId)||!s.memberId)throw Error('invalid_join');
      s.sessionId=r.sessionId;
      say('Guide found · opening direct audio stream…');
      void readStream(s);
    }catch(e){
      if(active!==s)return;
      stop(s,e.code===401?'Join not authorized. Ask your guide for the current invitation.':e.code===429?'Too many join attempts. Try again later.':
        e.code===409?'Room full or stream unavailable. Ask your guide.':
        'Direct audio stream stopped. Keep Guide studio open and join again.');
    }
  }
  join.addEventListener('click',()=>{void start();});
  leave.addEventListener('click',()=>{if(active)stop(active,'You left the tour.');});
  mute.addEventListener('click',()=>{
    const s=active;if(!s||!s.memberId)return;
    s.localMuted=!s.localMuted;resetAudio(s);
    mute.textContent=s.localMuted?'Resume my audio':'Mute my audio';
  });
  play.addEventListener('click',()=>{if(active)void active.context.resume().catch(()=>{});});
  latencyMode.addEventListener('change',()=>{
    if(active){resetAudio(active);configureLatency(active);updateMetrics(active);}
  });
  volume.addEventListener('input',()=>{if(active)active.gain.gain.value=Math.max(0,Math.min(2,Number(volume.value)/100));});
  // Local, opt-in short non-musical test beep; no microphone/network access.
  speakerTest.addEventListener('click',async()=>{
    let context;
    try{
      context=active?.context || new AC({latencyHint:'interactive'});
      const own=context!==active?.context;
      await context.resume();
      const oscillator=context.createOscillator(), gain=context.createGain(), t=context.currentTime;
      oscillator.frequency.value=660;gain.gain.setValueAtTime(0.08,t);
      gain.gain.exponentialRampToValueAtTime(0.001,t+0.20);
      oscillator.connect(gain);gain.connect(context.destination);
      oscillator.onended=()=>{if(own)void context.close().catch(()=>{});};
      oscillator.start(t);oscillator.stop(t+0.22);
    }catch(_){if(!active && context)void context.close().catch(()=>{});say('Speaker test could not start. Check browser audio output.');}
  });
  window.addEventListener('pagehide',()=>{if(active)stop(active,'You left the tour.');});
})();
''';
