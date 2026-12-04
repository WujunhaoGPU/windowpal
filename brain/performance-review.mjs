import {createServer} from 'node:http';
import {readFileSync,createReadStream} from 'node:fs';
import {catalog,performances,target} from './performance-catalog.mjs';
import {defaultTuning,tunedTarget,validateTuning} from './performance-tuning.mjs';

const root=new URL('../phone/Resources/VPet/',import.meta.url);
const ui=new URL('../previews/performance-review/',import.meta.url);
const manifest=JSON.parse(readFileSync(new URL('manifest.json',root)));
const textures=new Set(manifest.clips.flatMap(c=>c.frames.map(f=>'/assets/'+f.texture)));
const files=new Map([['/','index.html'],['/app.js','app.js'],['/styles.css','styles.css'],['/timeline.js','timeline.js']]);
const jsonHeaders={'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store'};

/** Local-only dashboard. No pairing token is sent to browser code or URLs.
 * Exact Host + Origin + non-simple header prevent DNS rebinding / cross-site writes.
 * It calls the same director; it never creates a second motor owner.
 */
export function createReviewServer({director,tuning}) {
  let run=null,serial=0,poseKey='';
  function observe() {
    if(!director.action||!director.id)return;
    if(run?.id!==director.id){run={id:director.id,action:director.action.id,tuning:director.tuning??defaultTuning,records:[]};poseKey='';}
    const p=director.pose;
    if(!p||p.id!==run.id||director.now()-director.lastSample>200)return;
    const key=p.id+':'+p.seq+':'+director.phase;
    if(key===poseKey)return;poseKey=key;
    const playing=director.phase==='playing';
    const record={seq:++serial,t:Math.max(0,director.now()-director.started)/1000,progress:p.progress,phase:director.phase,
      roll:p.roll,pitch:p.pitch};
    for(const axis of ['roll','pitch']){
      record['source'+axis]=playing?target(director.action,p.progress,axis).angle:null;
      record['target'+axis]=playing?tunedTarget(director.action,p.progress,axis,run.tuning).angle:null;
    }
    // Keep one run including its preparation/return, never an unbounded idle trace.
    if(!['idle','fault'].includes(director.phase)||!run.done){run.records.push(record);if(run.records.length>4000)run.records.shift();}
    run.done=['idle','fault'].includes(director.phase);
  }
  const server=createServer({requestTimeout:5000,headersTimeout:5000},async(req,res)=>{
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','no-referrer');
    res.setHeader('Content-Security-Policy',"default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'");
    const reply=(code,obj)=>{res.writeHead(code,jsonHeaders);res.end(JSON.stringify(obj));};
    const port=server.address()?.port;
    const hosts=[`127.0.0.1:${port}`,`localhost:${port}`];
    if(!['127.0.0.1','::1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress)||!hosts.includes(req.headers.host))return reply(403,{error:'仅允许本机打开'});
    if(req.headers['sec-fetch-site']==='cross-site')return reply(403,{error:'跨站请求已拒绝'});
    let url;try{url=new URL(req.url,`http://${req.headers.host}`);}catch{return reply(400,{error:'地址无效'});}
    if(req.method==='GET'){
      if(url.pathname==='/api/telemetry')return reply(200,director.telemetry?.snapshot(true)??{connected:false,fields:{}});
      if(url.pathname==='/api/catalog')return reply(200,{catalog,manifest,defaults:defaultTuning,tunings:tuning.values,warning:tuning.warning});
      if(url.pathname==='/api/state'){
        const after=url.searchParams.get('run')===run?.id?Number(url.searchParams.get('after')??0):0;
        return reply(200,{status:director.status(),pose:director.fresh(200)?{roll:director.pose.roll,pitch:director.pose.pitch,progress:director.pose.progress,activity:director.pose.activity}:null,
          run:run?{...run,records:run.records.filter(x=>x.seq>after)}:null});
      }
      let file,type;
      if(files.has(url.pathname)){file=new URL(files.get(url.pathname),ui);type=url.pathname.endsWith('.js')?'text/javascript':url.pathname.endsWith('.css')?'text/css':'text/html';}
      else if(textures.has(url.pathname)){file=new URL(url.pathname.slice('/assets/'.length),root);type='image/png';}
      else return reply(404,{error:'未找到'});
      res.setHeader('Content-Type',type+'; charset=utf-8');res.setHeader('Cache-Control',type==='image/png'?'private,max-age=86400':'no-cache');
      const stream=createReadStream(file);stream.on('error',()=>{if(!res.headersSent)reply(404,{error:'文件不可用'});else res.destroy();});stream.pipe(res);return;
    }
    if(req.method!=='POST')return reply(405,{error:'不支持的方法'});
    if(req.headers.origin!==`http://${req.headers.host}`||req.headers['x-windowpal-review']!=='1'||req.headers['content-type']!=='application/json')return reply(403,{error:'请从验收页面操作'});
    try {
      let body='';for await(const chunk of req){body+=chunk;if(body.length>8192)return reply(413,{error:'请求过大'});}
      const value=JSON.parse(body||'{}');
      if(url.pathname==='/api/stop'){
        director.pending=null;director.suite=[];director.stop('user stopped',true);return reply(200,director.status());
      }
      if(url.pathname==='/api/cancel'){director.cancel();return reply(200,director.status());}
      if(url.pathname==='/api/tuning')return reply(200,{tuning:tuning.save(value.action,value.tuning)});
      if(url.pathname==='/api/play'){
        if(value.action!=='all'&&!performances.has(value.action))return reply(400,{error:'未知动作'});
        // A busy click cannot accidentally enqueue a replay. Stop/finish first.
        if(director.phase!=='idle')return reply(409,{error:'当前动作尚未停止，请先停止或等待完成'});
        if(!director.phone||!director.bleReady||!director.fresh(200))return reply(409,{error:'手机或 OM6 尚未就绪'});
        if(value.action!=='all')tuning.save(value.action,validateTuning(value.tuning));
        const result=director.request(value.action);
        return reply(result.accepted?202:409,result.accepted?result:{error:result.reason});
      }
      return reply(404,{error:'未找到'});
    }catch(error){return reply(400,{error:error.message});}
  });
  return {server,observe};
}
