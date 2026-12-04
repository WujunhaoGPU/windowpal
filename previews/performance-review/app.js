import {layoutAt} from './timeline.js';
const $=id=>document.getElementById(id);
const fields=['rollScale','pitchScale','offsetMs'];
const phases={connecting:'等待连接',idle:'待机',preparing:'准备 · 固定起始姿态',arming:'准备 · 取得执行权',calibrating:'准备 · 试转测量',calibrationObserve:'准备 · 观察试转',settling:'准备 · 回到起点',starting:'正式演出即将开始',playing:'正式演出',returning:'结束 · 收稳',stopping:'正在停止',fault:'联动故障'};
const groups={1:'爬墙',2:'顶部攀爬',3:'下落',4:'走路与快走',5:'躲藏与探头',6:'跳绳',7:'蹲下与起身',8:'擦玻璃',9:'玩水与泡泡',10:'触摸互动',11:'提起与放下',12:'开心与音乐'};
let data,actions=[],selected,images=new Map(),assetGeneration=0,assetsReady=false;
let state=null,run=null,records=[],cursor=0,axis='roll',localPlaying=false,previewMs=0,previousTime=0,pending=false;
const drafts=new Map(),saved=new Map();
function message(text=''){$('error').textContent=text;$('error').hidden=!text;}
async function api(path,value){
  const response=await fetch('/api/'+path,{signal:AbortSignal.timeout(4000),...(value===undefined?{cache:'no-store'}:{method:'POST',headers:{'Content-Type':'application/json','X-WindowPal-Review':'1'},body:JSON.stringify(value)})});
  const result=await response.json();if(!response.ok)throw Error(result.error||'操作未完成');return result;
}
function tuning(){return {rollScale:+$('rollScale').value/100,pitchScale:+$('pitchScale').value/100,offsetMs:+$('offsetMs').value};}
function showValues(){
  const value=tuning();for(const field of fields)$(`${field}-value`).textContent=field==='offsetMs'?(value[field]===0?'原设定':`${value[field]>0?'提前':'延后'} ${Math.abs(value[field])} ms`):`${Math.round(value[field]*100)}%`;
  drafts.set(selected.id,value);const dirty=JSON.stringify(value)!==JSON.stringify(saved.get(selected.id));
  $('saved').textContent=dirty?'有修改 · 下次重播生效':'已保存 · 下次重播使用';
}
function setTuning(value){for(const field of fields)$(field).value=field==='offsetMs'?value[field]:Math.round(value[field]*100);showValues();}
async function selectAction(id){
  selected=actions.find(a=>a.id===id)??actions[0];$('action').value=selected.id;
  localPlaying=false;previewMs=0;images=new Map();assetsReady=false;const generation=++assetGeneration;
  $('pet').hidden=true;$('loading').hidden=false;$('loading').textContent='正在读取原图…';
  $('timeline').max=selected.durationMs/1000;$('action-index').textContent=`${actions.indexOf(selected)+1} / ${actions.length}`;
  $('strategy').textContent=selected.axes.length?`跟随轴向：${selected.axes.map(a=>a==='roll'?'左右':'俯仰').join('、')} · ${(selected.durationMs/1000).toFixed(1)} 秒`:'云台全程保持静止 · 原动画与边缘互动';
  setTuning(drafts.get(selected.id)??saved.get(selected.id));
  $('rollScale').disabled=!selected.axes.includes('roll');$('pitchScale').disabled=!selected.axes.includes('pitch');$('offsetMs').disabled=!selected.axes.length;
  const paths=[...new Set(selected.stages.flatMap(s=>data.manifest.clips.find(c=>c.id===s.asset&&c.phase===s.phase).frames.map(f=>f.texture)))];
  let index=0;const loaded=new Map();
  try{
    await Promise.all(Array.from({length:4},async()=>{while(index<paths.length&&generation===assetGeneration){const path=paths[index++],img=new Image();img.src='/assets/'+path;await img.decode();loaded.set(path,img);}}));
    if(generation!==assetGeneration)return;images=loaded;assetsReady=true;$('loading').hidden=true;$('pet').hidden=false;drawFrame();
  }catch{if(generation===assetGeneration){$('loading').textContent='原图加载失败，可重新选择动作';message('部分原动画未能读取，请重新选择动作。');}}
  controls();
}
function drawFrame(){
  if(!selected||!assetsReady)return;
  const layout=layoutAt(selected,data.catalog,data.manifest,previewMs);
  const pet=$('pet');const src=images.get(layout.frame.texture)?.src;
  if(src&&pet.src!==src)pet.src=src;
  Object.assign(pet.style,{left:layout.left/852*100+'%',top:layout.top/393*100+'%',width:layout.width/852*100+'%',height:layout.height/393*100+'%'});
  $('timeline').value=previewMs/1000;$('time').textContent=`${(previewMs/1000).toFixed(1)} / ${(selected.durationMs/1000).toFixed(1)} 秒`;
  const stageIndex=selected.stages.indexOf(layout.stage)+1;
  $('stage-info').textContent=`片段 ${stageIndex}/${selected.stages.length} · ${layout.stage.asset} / ${layout.stage.phase}`;
}
function controls(){
  const status=state?.status,ready=status?.phone&&status?.bleReady&&status?.poseAgeMs<200;
  const busy=status&&!['idle','fault','connecting'].includes(status.phase);
  $('play').disabled=pending||!ready||status.phase!=='idle'||!assetsReady;
  $('all').disabled=pending||!ready||status.phase!=='idle';
  $('cancel').disabled=pending||!busy;$('stop').disabled=!status?.bleReady||status.phase==='stopping';
  $('preview').disabled=!assetsReady||busy;$('timeline').disabled=!assetsReady||busy;
  $('preview').textContent=localPlaying?'暂停预览':'只看动画';
  $('connection').textContent=ready?'iPhone 与 OM6 已连接':!status?'服务未连接':!status.phone?'等待 iPhone':!status.bleReady?'等待 OM6':'姿态反馈过期';
  $('connection').classList.toggle('ready',!!ready);
  $('phase').textContent=phases[status?.phase]??'等待连接';
  $('phase-detail').textContent=status?.phase==='playing'?'正在跟随手机动画进度':status?.phase==='idle'?'每次重播沿用现有试转流程':status?.phase==='fault'?(status.last?.faultReason||status.last?.reason||'检查设备连接后重启服务'):'参数编辑不会打断当前动作';
  $('preview-mode').textContent=busy&&status.action===selected?.id?'跟随手机进度':localPlaying?'本地播放中':'本地预览';
}
async function command(fn){if(pending)return;pending=true;message();controls();try{await fn();}catch(error){message(error.message);}finally{pending=false;controls();}}
async function poll(){
  try{
    const next=await api(`state?run=${encodeURIComponent(run?.id??'')}&after=${cursor}`);state=next;
    if(next.run){
      if(run?.id!==next.run.id){records=[];cursor=0;localPlaying=false;if(actions.some(a=>a.id===next.run.action)&&selected?.id!==next.run.action)void selectAction(next.run.action);}
      run=next.run;records.push(...run.records);if(records.length>4000)records.splice(0,records.length-4000);
      cursor=records.at(-1)?.seq??0;
    }
    if(next.status.phase==='playing'&&next.pose?.activity===selected?.id){previewMs=Math.min(selected.durationMs,next.pose.progress*1000);drawFrame();}
    controls();drawChart();
  }catch{state=null;controls();}
  setTimeout(poll,150);
}
function drawChart(){
  const canvas=$('chart'),rect=canvas.getBoundingClientRect(),ratio=window.devicePixelRatio||1;
  canvas.width=Math.round(rect.width*ratio);canvas.height=Math.round(rect.height*ratio);
  const ctx=canvas.getContext('2d');ctx.scale(ratio,ratio);
  const w=rect.width,h=rect.height,left=36,right=12,top=22,bottom=24;
  const series=run?.action===selected?.id?records:[];
  $('chart-empty').hidden=series.length>0;
  const extent=Math.max(axis==='roll'?6:3,...series.flatMap(r=>[Math.abs(r[axis]??0),Math.abs(r['source'+axis]??0),Math.abs(r['target'+axis]??0)]));
  const limit=Math.ceil(extent+1),duration=Math.max(5,series.at(-1)?.t??0);
  const x=t=>left+t/duration*(w-left-right),y=v=>top+(limit-v)/(2*limit)*(h-top-bottom);
  let previous;
  for(const row of series){if(previous&&previous.phase!=='playing'){ctx.fillStyle=['returning','stopping','idle'].includes(previous.phase)?'#89dcc10d':'#e4bd7912';ctx.fillRect(x(previous.t),top,Math.max(1,x(row.t)-x(previous.t)),h-top-bottom);}previous=row;}
  ctx.font='11px -apple-system, sans-serif';ctx.fillStyle='#b7b8c1';ctx.strokeStyle='#363841';ctx.lineWidth=1;
  for(const value of [-limit,0,limit]){ctx.beginPath();ctx.moveTo(left,y(value));ctx.lineTo(w-right,y(value));ctx.stroke();ctx.fillText(`${value}°`,0,y(value)+4);}
  for(let i=0;i<=4;i++){const t=duration*i/4;ctx.fillText(`${t.toFixed(1)}s`,Math.min(w-32,x(t)-9),h-3);}
  let lastLabel='',lastX=-100;
  for(const row of series){const label=row.phase==='playing'?'演出':['returning','stopping','idle'].includes(row.phase)?'收稳':'准备';if(label!==lastLabel){if(x(row.t)-lastX>38){ctx.fillStyle=label==='准备'?'#e4bd79':'#b7b8c1';ctx.fillText(label,x(row.t)+2,12);lastX=x(row.t);}lastLabel=label;}}
  for(const [key,color,dash] of [['source'+axis,'#a8abb6',[6,5]],['target'+axis,'#e1d9f2',[2,3]],[axis,'#89dcc1',[]]]){
    ctx.strokeStyle=color;ctx.setLineDash(dash);ctx.lineWidth=key===axis?2:1.5;ctx.beginPath();let open=false;
    for(const row of series){const v=row[key];if(v==null){open=false;continue;}if(open)ctx.lineTo(x(row.t),y(v));else ctx.moveTo(x(row.t),y(v));open=true;}ctx.stroke();
  }ctx.setLineDash([]);
  const errors=series.filter(r=>r.phase==='playing').map(r=>r['target'+axis]-r[axis]);
  $('actual-value').textContent=state?.pose?`${state.pose[axis].toFixed(2)}°`:'—';
  $('rms').textContent=errors.length?`${Math.sqrt(errors.reduce((s,x)=>s+x*x,0)/errors.length).toFixed(2)}°`:'—';
  $('max-error').textContent=errors.length?`${Math.max(...errors.map(Math.abs)).toFixed(2)}°`:'—';
  const last=state?.status.last;
  $('stopped').textContent=last&&run&&last.id===run.id?(last.stopConfirmed?'已确认':'待确认'):'—';
}
function animate(time){
  if(localPlaying){previewMs+=(time-previousTime);if(previewMs>=selected.durationMs){previewMs=selected.durationMs;localPlaying=false;controls();}drawFrame();}
  previousTime=time;requestAnimationFrame(animate);
}
async function start(){
  try{
    data=await api('catalog');actions=data.catalog.actions.filter(a=>!a.hidden);
    for(const action of actions)saved.set(action.id,{...(data.tunings[action.id]??data.defaults)});
    for(const group of [...new Set(actions.map(a=>a.group))]){
      const optionGroup=document.createElement('optgroup');optionGroup.label=groups[group]??'边界串联';
      for(const a of actions.filter(a=>a.group===group)){const option=document.createElement('option');option.value=a.id;option.textContent=a.label;optionGroup.append(option);} $('action').append(optionGroup);
    }
    $('action').disabled=false;await selectAction('happy');if(data.warning)message(data.warning);
    $('action').addEventListener('change',()=>void selectAction($('action').value));
    for(const [id,direction] of [['previous',-1],['next',1]])$(id).onclick=()=>void selectAction(actions[(actions.indexOf(selected)+direction+actions.length)%actions.length].id);
    for(const field of fields)$(field).oninput=showValues;
    $('reset').onclick=()=>setTuning(data.defaults);
    $('save').onclick=()=>command(async()=>{const value=tuning();await api('tuning',{action:selected.id,tuning:value});saved.set(selected.id,value);showValues();});
    $('play').onclick=()=>command(async()=>{localPlaying=false;const id=selected.id,value=tuning();await api('play',{action:id,tuning:value});saved.set(id,value);showValues();});
    $('all').onclick=()=>command(()=>api('play',{action:'all'}));
    $('cancel').onclick=()=>command(()=>api('cancel',{}));
    // Stop must remain available while another HTTP request is still awaiting a reply.
    $('stop').onclick=async()=>{try{await api('stop',{});}catch(error){message(error.message);}};
    $('preview').onclick=()=>{if(previewMs>=selected.durationMs)previewMs=0;localPlaying=!localPlaying;controls();};
    $('timeline').oninput=()=>{localPlaying=false;previewMs=+$('timeline').value*1000;drawFrame();controls();};
    document.querySelectorAll('[data-axis]').forEach(button=>button.onclick=()=>{axis=button.dataset.axis;document.querySelectorAll('[data-axis]').forEach(b=>b.setAttribute('aria-pressed',String(b===button)));drawChart();});
    $('export').onclick=()=>{
      const blob=new Blob([JSON.stringify({revision:data.catalog.revision,action:selected.id,savedTuning:saved.get(selected.id),run:run?.action===selected.id?{...run,records}:null,result:state?.status.last},null,2)],{type:'application/json'});
      const url=URL.createObjectURL(blob),link=document.createElement('a');link.href=url;link.download=`windowpal-${selected.id}.json`;link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
    };
    new ResizeObserver(()=>{drawFrame();drawChart();}).observe($('stage'));
    requestAnimationFrame(animate);void poll();
  }catch(error){message('验收服务暂不可用：'+error.message);$('loading').textContent='无法连接验收服务';}
}
void start();
