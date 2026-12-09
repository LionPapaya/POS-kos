const {chromium,webkit}=require('/tmp/pos-replay-check/node_modules/playwright');
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const out=__dirname,base='http://127.0.0.1:8766/';
const bodyNames=['Kerbin','Moho','Eve','Gilly','Mun','Minmus','Duna','Ike','Dres','Jool','Laythe','Vall','Tylo','Bop','Pol','Eeloo'];
(async()=>{
 const report={started:new Date().toISOString(),browsers:{}};
 for(const [name,engine] of [['chromium',chromium],['webkit',webkit]]){
  const browser=await engine.launch({headless:true,...(name==='chromium'?{executablePath:'/Users/leonlackas/Library/Caches/ms-playwright/chromium-1234/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing'}:{})});
  try{
   const context=await browser.newContext({viewport:{width:1440,height:1000}});
   await context.route('**/*',route=>route.request().url().startsWith(base)?route.continue():route.abort());
   const page=await context.newPage(),errors=[],failedResponses=[],checks=[];
   page.on('pageerror',e=>errors.push(e.message));page.on('console',m=>{if(m.type()==='error')errors.push(m.text());});
   page.on('response',r=>{if(r.status()>=400)failedResponses.push({url:r.url(),status:r.status()});});
   const get=()=>page.evaluate(async()=>(await import('/replay.js')).getReplayDiagnostics());
   const ready=()=>page.waitForFunction(async()=>{const d=(await import('/replay.js')).getReplayDiagnostics();return d.modelReady&&d.paintReady&&!d.renderError;},null,{timeout:60000});
   const seek=async t=>{await page.locator('#timeline').evaluate((element,value)=>{element.value=value;element.dispatchEvent(new Event('input'));},t);return get();};
   await page.goto(base);await page.locator('#demo').click();await ready();await page.waitForLoadState('networkidle');
   await page.locator('#engine-demo').click();await ready();
   const engineSeek=async t=>{const d=await seek(t);return d.enginePlumes;};
   let ed=await engineSeek(6);assert.equal(ed.visibleNozzles,16);assert.equal(ed.rapierMode,'air');
   ed=await engineSeek(9.9);assert.equal(ed.rapierMode,'air');
   ed=await engineSeek(10);assert.equal(ed.rapierMode,'closed');
   ed=await engineSeek(12);assert.equal(ed.visibleNozzles,18);
   ed=await engineSeek(24);assert.equal(ed.visibleNozzles,2);
   ed=await engineSeek(34);assert.equal(ed.visibleNozzles,0);
   await page.locator('#plume-style').selectOption('off');assert.equal((await get()).enginePlumes.visibleNozzles,0);
   await page.locator('#camera-mode').selectOption('orbit');
   for(const style of ['waterfall','compact','cinematic']) {
    await page.locator('#plume-style').selectOption(style);await engineSeek(12);
    assert.equal((await get()).enginePlumes.visibleNozzles,18);
    await page.screenshot({path:path.join(out,`${name}-engine-${style}-orbit.png`)});
   }
   await page.locator('#plume-style').selectOption('waterfall');await engineSeek(24);
   await page.screenshot({path:path.join(out,`${name}-engine-nerv-orbit.png`)});
   await page.locator('#camera-mode').selectOption('chase');await engineSeek(6);
   await page.screenshot({path:path.join(out,`${name}-engine-waterfall-chase.png`)});
   await engineSeek(12);const deterministic=(await get()).enginePlumes;
   await page.waitForTimeout(220);assert.deepEqual((await get()).enginePlumes,deterministic);
   await engineSeek(34);await engineSeek(12);assert.deepEqual((await get()).enginePlumes,deterministic);
   await page.locator('#plume-style').selectOption('compact');await page.reload();
   await page.waitForFunction(()=>document.querySelector('#plume-style').value==='compact');
   await page.locator('#engine-demo').click();await ready();await engineSeek(1);
   assert.ok(Math.abs((await get()).enginePlumes.rapierPower-1/6)<1e-6);
   await page.locator('#plume-style').selectOption('waterfall');
   await page.locator('#camera-mode').selectOption('orbit');
   const volumePixels=await page.evaluate(()=>{
    const host=document.querySelector('#scene'), timeline=document.querySelector('#timeline'), style=document.querySelector('#plume-style');
    const canvas=host.querySelector('canvas'), gl=canvas.getContext('webgl2') || canvas.getContext('webgl');
    let previous={yaw:.55,pitch:.25};const results=[];
    const pixels=mode=>{style.value=mode;style.dispatchEvent(new Event('change'));const data=new Uint8Array(canvas.width*canvas.height*4);gl.readPixels(0,0,canvas.width,canvas.height,gl.RGBA,gl.UNSIGNED_BYTE,data);return data;};
    for(const time of [6,24]) for(const angle of [{name:'rear',yaw:0,pitch:.05},{name:'right',yaw:Math.PI/2,pitch:.05},{name:'left',yaw:-Math.PI/2,pitch:.05},{name:'above-planet',yaw:Math.PI/2,pitch:1.35},{name:'underside',yaw:Math.PI/2,pitch:-1.1}]) {
     try{host.onpointerdown({clientX:0,clientY:0,pointerId:1});}catch{}
     host.onpointermove({clientX:(angle.yaw-previous.yaw)/.009,clientY:(angle.pitch-previous.pitch)/.009});host.onpointerup();previous=angle;
     timeline.value=time;timeline.dispatchEvent(new Event('input'));
     const off=pixels('off'),on=pixels('waterfall');let changed=0;
     for(let i=0;i<off.length;i+=4)if(Math.max(on[i]-off[i],on[i+1]-off[i+1],on[i+2]-off[i+2])>10)changed++;
     let foregroundBoost=null;
     if(time===24 && angle.name==='rear') {
      const program=gl.getParameter(gl.CURRENT_PROGRAM),mv=gl.getUniform(program,gl.getUniformLocation(program,'modelViewMatrix')),pr=gl.getUniform(program,gl.getUniformLocation(program,'projectionMatrix'));
      const v=[mv[8]*.3+mv[12],mv[9]*.3+mv[13],mv[10]*.3+mv[14],1];
      const clip=[0,0,0,0].map((_,r)=>v.reduce((sum,n,k)=>sum+pr[k*4+r]*n,0));
      const x=Math.round((clip[0]/clip[3]+1)*canvas.width/2),y=Math.round((clip[1]/clip[3]+1)*canvas.height/2),i=(y*canvas.width+x)*4;
      foregroundBoost=Math.max(on[i]-off[i],on[i+1]-off[i+1],on[i+2]-off[i+2]);
     }
     results.push({time,angle:angle.name,visiblePlumePixels:changed,foregroundBoost});
    }
    return results;
   });
   for(const result of volumePixels)assert.ok(result.visiblePlumePixels>20,`Missing volumetric exhaust: ${JSON.stringify(result)}`);
   assert.ok(volumePixels.find(v=>v.foregroundBoost!==null).foregroundBoost>10,'NERV bell incorrectly occludes gas in front of it');
   checks.push('visible volumetric plume pixels from rear, both sides, above planet and underside for RAPIER and NERV');
   checks.push('engine demo family/mode boundaries, nozzle counts, style selection, persistence and deterministic scrub');
   await page.locator('#demo').click();await ready();await page.waitForLoadState('networkidle');
   let d=await seek(24);assert.ok(Math.abs(d.groundClearanceMetres)<.03);assert.equal(d.positionOffsetMetres,0);assert.deepEqual(d.position,d.recordedPosition);assert.ok(d.runwayAltitude<d.cockpitRunwayAltitude);assert.equal(d.cockpitRunwayAltitude,72);assert.ok(d.runwayContactSamples>0);assert.equal(d.gearAssemblies,5);assert.equal(d.airbrakePanels,4);assert.ok(d.paintCoverage>.85);assert.deepEqual(d.paintErrors,[]);checks.push('paint, cockpit datum, unchanged trajectory and landed contact');
   await page.screenshot({path:path.join(out,`${name}-runway.png`)});
   assert.ok(Math.abs((await seek(9)).gearExtension-.4)<1e-6);assert.ok(Math.abs((await seek(15)).airbrakeExtension-1/3.5)<1e-6);checks.push('gear and airbrake travel');
   const a=await seek(5.1),b=await seek(5.4);assert.equal(a.active,b.active);assert.notDeepEqual(a.position,b.position);assert.equal(a.positionOffsetMetres,0);assert.deepEqual(a.position,a.recordedPosition);assert.match(await page.locator('#sample-info').textContent(),/2\.00 s/);checks.push('within-sample smoothing preserves recorded trajectory');
   d=await seek(5);assert.equal(d.positionOffsetMetres,0);assert.deepEqual(d.position,d.recordedPosition);d=await seek(5.3);assert.equal(d.positionOffsetMetres,0);assert.deepEqual(d.position,d.recordedPosition);checks.push('airborne and interpolated trajectory position invariance');
   await page.locator('#raw-details').evaluate(e=>e.open=true);const rawA=await page.locator('#variables').textContent();await seek(5.7);assert.equal(await page.locator('#variables').textContent(),rawA);checks.push('raw inspector remains recorded');
   await page.locator('#smoothing').uncheck();const c=await seek(5.1),e=await seek(5.4);assert.deepEqual(c.position,e.position);await page.locator('#smoothing').check();checks.push('original stepped comparison');
   await seek(17.9);assert.match(await page.locator('#phase-detail').textContent(),/FLYING/);assert.doesNotMatch(await page.locator('#events').textContent(),/touchdown/);await seek(18);assert.match(await page.locator('#phase-detail').textContent(),/LANDED/);assert.match(await page.locator('#events').textContent(),/touchdown/);checks.push('discrete states and events');
   await seek(2);await page.locator('#play').click();let start=performance.now(),before=(await get()).playbackTime;await page.waitForTimeout(1200);let end=performance.now(),after=(await get()).playbackTime;const rate=(after-before)/((end-start)/1000);assert.ok(rate>.85&&rate<1.15,`1x ratio ${rate}`);await page.locator('#play').click();const paused=(await get()).playbackTime;await page.waitForTimeout(220);assert.equal((await get()).playbackTime,paused);
   await page.locator('#speed').selectOption('4');await page.locator('#play').click();start=performance.now();before=(await get()).playbackTime;await page.waitForTimeout(800);end=performance.now();after=(await get()).playbackTime;const fast=(after-before)/((end-start)/1000);assert.ok(fast>3.5&&fast<4.5,`4x ratio ${fast}`);await page.locator('#play').click();checks.push('1x, 4x and pause');
   await page.locator('#camera-mode').selectOption('global');await page.waitForLoadState('networkidle');await page.screenshot({path:path.join(out,`${name}-kerbin.png`)});
   const loaded=[];
   for(const body of bodyNames){
    const csv=`mission_time,ut,body,latitude,longitude,altitude,heading,pitch,roll,vessel_status\n0,100,${body},0,0,100000,90,0,0,ORBITING\n40,140,${body},0,1,100000,90,0,0,ORBITING\n`;
    await page.locator('#flight-file').setInputFiles({name:'synthetic.csv',mimeType:'text/csv',buffer:Buffer.from(csv)});await page.locator('#load').click();
    await page.waitForFunction(async expected=>{const x=(await import('/replay.js')).getReplayDiagnostics();return x.modelReady&&x.paintReady&&x.sampleCount===2&&x.body===expected&&!x.renderError;},body,{timeout:60000});
    await page.waitForLoadState('networkidle');d=await get();assert.ok(d.planetTexture.startsWith('assets/'));assert.equal(d.body,body);assert.deepEqual(d.paintErrors,[]);loaded.push(body);
   }
   checks.push('16 offline body packs and repeated context cleanup');
   const fallback=`mission_time,ut,body,latitude,longitude,altitude,heading,pitch,roll,vessel_status,gear_actual,runway_start_latitude,runway_start_longitude,runway_end_latitude,runway_end_longitude,runway_heading,runway_altitude\n0,100,Kerbin,0,0,1000,90,0,0,FLYING,1,0,-0.01,0,0.01,90,1000\n40,140,Kerbin,0,1,1000,90,0,0,FLYING,1,0,-0.01,0,0.01,90,1000\n`;
   await page.locator('#flight-file').setInputFiles({name:'fallback.csv',mimeType:'text/csv',buffer:Buffer.from(fallback)});await page.locator('#load').click();await page.waitForFunction(async()=>{const x=(await import('/replay.js')).getReplayDiagnostics();return x.modelReady&&x.paintReady&&x.sampleCount===2&&!x.renderError;},{timeout:60000});d=await seek(0);assert.equal(d.cockpitRunwayAltitude,1000);assert.ok(d.runwayAltitude<1000);assert.equal(d.runwayContactSamples,0);assert.equal(d.positionOffsetMetres,0);checks.push('no-contact fallback lowers pavement and preserves aircraft position');
   assert.deepEqual(errors,[]);assert.deepEqual(failedResponses,[]);checks.push('no script, shader or resource errors');
   report.browsers[name]={passed:true,checks,oneXRate:rate,fourXRate:fast,volumePixels,bodies:loaded,errors,failedResponses};console.log(name,JSON.stringify(report.browsers[name]));
  }finally{await browser.close();}
 }
 report.finished=new Date().toISOString();fs.writeFileSync(path.join(out,'browser-report.json'),JSON.stringify(report,null,2)+'\n');
})().catch(error=>{console.error(error);process.exitCode=1;});
