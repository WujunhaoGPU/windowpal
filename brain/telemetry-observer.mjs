import {spawn} from 'node:child_process';
import {createInterface} from 'node:readline';
import {readFileSync,mkdirSync,appendFileSync,writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {join} from 'node:path';
import {GimbalTelemetry} from './gimbal-telemetry.mjs';
// Explicit, finite, observer-only BLE session. Never sends speed, arm, calibration,
// mode changes or motor suspend/resume. The existing process lock prevents sharing.
const root=fileURLToPath(new URL('../',import.meta.url));
const seconds=Number(process.argv[2]??60);
if(!Number.isFinite(seconds)||seconds<10||seconds>600)throw Error('采集时长须为 10–600 秒');
const device=process.env.OM6_DEVICE??readFileSync(join(root,'.runtime/om6-device'),'utf8').trim();
const directory=join(root,'.runtime/telemetry',new Date().toISOString().replaceAll(':','-'));
mkdirSync(directory,{recursive:true,mode:0o700});
const mounting=process.env.OM6_SCREEN_ROLL_OFFSET_DEG;
if(mounting!==undefined&&(!mounting.trim()||!Number.isFinite(Number(mounting))))throw Error('Invalid explicit screen mounting offset');
const telemetry=new GimbalTelemetry(undefined,{screenRollOffsetDeg:mounting===undefined?null:Number(mounting)});
const driver=spawn(join(root,'tools/om6/run-servo'),[device,'--observe'],{cwd:root,stdio:['pipe','pipe','pipe']});
let closing=false,failed=false;
const log=e=>appendFileSync(join(directory,'packets.ndjson'),JSON.stringify({at:new Date().toISOString(),...e})+'\n',{mode:0o600});
createInterface({input:driver.stdout}).on('line',line=>{try{const e=JSON.parse(line);log(e);telemetry.consume(e);if(e.type==='error'){failed=true;console.error(e.message);}}catch{}});
createInterface({input:driver.stderr}).on('line',line=>console.error(line));
function close(){if(closing)return;closing=true;clearInterval(progress);clearTimeout(deadline);if(!driver.stdin.destroyed)driver.stdin.end('{"op":"shutdown"}\n');}
const progress=setInterval(()=>{
  const s=telemetry.snapshot();writeFileSync(join(directory,'status.json'),JSON.stringify(s,null,2),{mode:0o600});
  console.log(JSON.stringify({connected:s.connected,position:s.fields.position,battery:s.fields.battery,temperature:s.fields.temperature,rssi:s.fields.rssi,packets:s.counts,queries:Object.fromEntries(Object.entries(s.queries).map(([k,v])=>[k,v.state]))}));
},2000);
const deadline=setTimeout(close,seconds*1000);
driver.stdin.on('error',()=>{});
driver.on('error',e=>{failed=true;process.exitCode=1;console.error(e.message);close();});
driver.on('exit',code=>{clearInterval(progress);clearTimeout(deadline);telemetry.consume({type:'exit'});writeFileSync(join(directory,'report.json'),JSON.stringify(telemetry.snapshot(true),null,2),{mode:0o600});if(code===2)console.error('云台正由其他联动进程占用，请先在原终端结束联动服务。');console.log('采集报告：'+directory);process.exitCode=failed||code!==0?1:0;});
for(const sig of ['SIGINT','SIGTERM','SIGHUP'])process.once(sig,close);
console.log(`只读采集 ${seconds} 秒；不发送运动、回中、标定或模式切换命令。`);
