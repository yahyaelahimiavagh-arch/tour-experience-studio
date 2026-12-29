/// Same-origin authenticated HTTP PCM receiver. No ICE, WebRTC, WebSockets,
/// external scripts, secure-context-only AudioWorklet, or guest capture.
const webGuestPcmJs = r'''
(() => {
  'use strict';
  const el = id => document.getElementById(id);
  const join=el('join'), leave=el('leave'), mute=el('mute'), play=el('play');
  const pin=el('pin'), pinLabel=el('pinLabel'), status=el('status');
  const diagnostics=el('diagnostics'), metrics=el('metrics');
  const AC=window.AudioContext || window.webkitAudioContext;
  const isToken=value=>typeof value==='string' && /^[a-f0-9]{32}$/.test(value);
  const invite=location.hash.slice(1), hasInvite=isToken(invite);
  if(hasInvite) {try{history.replaceState(null,'','/');}catch(_){}}
  let active=null;
  const say=message=>{status.textContent=message;};
  const credential=()=>hasInvite?invite:pin.value.trim();
  const allowed=()=>!!AC && (hasInvite || /^[0-9]{6}$/.test(credential()));
  pinLabel.hidden=hasInvite || !AC;
  join.disabled=!allowed();
  pin.addEventListener('input',()=>{if(!active)join.disabled=!allowed();});
  say(!AC?'This browser does not support audio playback. Try Chrome.':
    hasInvite?'Ready · direct hotspot audio.':'Enter the PIN on your guide’s phone.');

  async function request(path, token, method, body, timeout=6000) {
    const controller=new AbortController();
    const timer=setTimeout(()=>controller.abort(),timeout);
    try {
      const response=await fetch(path,{method,credentials:'omit',cache:'no-store',
        redirect:'error',signal:controller.signal,headers:{
          Authorization:'Bearer '+token,...(body===undefined?{}:{'Content-Type':'application/json'})},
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
    s.nodes.clear(); s.nextTime=0;
  }
  function stop(s,message){
    if(active!==s)return;
    active=null; s.authorized=false;
    clearTimeout(s.poll); clearTimeout(s.openTimer);
    s.controller?.abort(); resetAudio(s);
    if(s.context)void s.context.close().catch(()=>{});
    release(s);
    join.hidden=false;join.disabled=!allowed();join.textContent='Join again';
    pinLabel.hidden=hasInvite;leave.hidden=mute.hidden=play.hidden=diagnostics.hidden=true;
    say(message);
  }
  function schedule(s,frame){
    if(active!==s || !s.authorized || s.localMuted || s.hostMuted ||
       s.context.state!=='running')return;
    const now=s.context.currentTime;
    // At most 180 ms scheduled ahead. Underflow restarts a short live buffer;
    // accumulated network frames are dropped rather than replaying history.
    if(s.nextTime>now+0.18){s.dropped++;return;}
    if(s.nextTime<now+0.015)s.nextTime=now+0.055;
    const buffer=s.context.createBuffer(1,480,48000);
    const out=buffer.getChannelData(0), view=new DataView(frame.buffer,frame.byteOffset,frame.byteLength);
    for(let i=0;i<480;i++)out[i]=view.getInt16(8+i*2,true)/32768;
    const node=s.context.createBufferSource();
    node.buffer=buffer;node.connect(s.context.destination);
    s.nodes.add(node);node.onended=()=>s.nodes.delete(node);
    node.start(s.nextTime);s.nextTime+=0.010;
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
      // Discard older frames from a burst, even if the output queue is empty.
      if(frames-i>8)s.dropped++;else schedule(s,frame);
      at+=968;
    }
    s.pending=bytes.slice(at);
  }
  async function heartbeat(s){
    if(active!==s)return;
    try{
      const r=await request(memberPath(s,'status'),s.token,'GET');
      if(active!==s)return;
      if(r.sessionId!==s.sessionId || typeof r.hostMuted!=='boolean')throw Error('invalid_status');
      s.failures=0;s.hostMuted=r.hostMuted;
      const allowed=r.answered===true && r.connection==='connected' && s.header;
      if(!allowed || s.hostMuted)resetAudio(s);
      s.authorized=allowed;
      mute.hidden=!allowed; diagnostics.hidden=!allowed;
      play.hidden=!allowed || s.context.state==='running';
      metrics.textContent='Direct TCP · PCM packets: '+s.received+' · dropped locally: '+s.dropped;
      if(allowed){
        if(!s.hostMuted && Date.now()-s.lastFrame>6000){
          stop(s,'Connected, but no microphone frames arrived. Keep Guide studio open and restart the tour.');return;
        }
        say(s.hostMuted?'The guide has muted the microphone.':s.localMuted?'Your audio is muted.':
          s.context.state!=='running'?'Connected · tap Play audio.':
          s.received?'Connected · direct hotspot audio.':'Connected · waiting for microphone frames…');
      }else say('Opening direct audio stream…');
    }catch(e){
      if(active!==s)return;
      s.authorized=false;resetAudio(s);
      if([401,403,404,410].includes(e.code)||++s.failures>=2){
        stop(s,'Local connection ended. Check the guide’s hotspot and join again.');return;
      }
      say('Checking the guide’s local connection…');
    }
    if(active===s)s.poll=setTimeout(()=>heartbeat(s),1000);
  }
  async function readStream(s){
    s.controller=new AbortController();
    s.openTimer=setTimeout(()=>s.controller.abort(),8000);
    const r=await fetch(memberPath(s,'audio'),{method:'GET',headers:{Authorization:'Bearer '+s.token},
      credentials:'omit',cache:'no-store',redirect:'error',signal:s.controller.signal});
    clearTimeout(s.openTimer);
    if(!r.ok || !r.body)throw Error('stream_unavailable');
    if(active!==s)return;
    const reader=r.body.getReader();
    try{
      while(active===s){
        const {value,done}=await reader.read();
        if(done)throw Error('stream_ended');
        const hadHeader=s.header;
        consume(s,value);
        if(s.header && !hadHeader)void heartbeat(s);
      }
    }finally{try{await reader.cancel();}catch(_){}}
  }
  async function start(){
    if(active||!allowed())return;
    // Start Web Audio from the actual click, before asynchronous signaling.
    let context;
    try {context=new AC();void context.resume().catch(()=>{});}
    catch(_){say('Browser audio could not start. Try Chrome.');return;}
    const s={context,nodes:new Set(),pending:new Uint8Array(0),nextTime:0,
      header:false,authorized:false,hostMuted:false,localMuted:false,received:0,
      dropped:0,failures:0,lastFrame:Date.now()};
    active=s;join.hidden=pinLabel.hidden=true;leave.hidden=false;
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
      await readStream(s);
    }catch(e){
      if(active!==s)return;
      stop(s,e.code===401?'Incorrect PIN or expired QR.':e.code===429?'Too many PIN attempts. Try again later.':
        e.code===409?'Room full or stream unavailable. Ask your guide.':
        'Direct audio stream stopped. Keep Guide studio open and join again.');
    }
  }
  join.addEventListener('click',()=>{void start();});
  leave.addEventListener('click',()=>{if(active)stop(active,'You left the tour.');});
  mute.addEventListener('click',()=>{
    const s=active;if(!s||!s.authorized)return;
    s.localMuted=!s.localMuted;resetAudio(s);
    mute.textContent=s.localMuted?'Resume my audio':'Mute my audio';
  });
  play.addEventListener('click',()=>{if(active)void active.context.resume().catch(()=>{});});
  window.addEventListener('pagehide',()=>{if(active)stop(active,'You left the tour.');});
})();
''';
