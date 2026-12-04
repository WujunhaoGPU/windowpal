import {readFileSync,writeFileSync} from 'node:fs';
import {GimbalTelemetry} from '../brain/gimbal-telemetry.mjs';
const [input,output]=process.argv.slice(2);
if(!input)throw new Error('Usage: node scripts/replay-telemetry.mjs packets.ndjson [report.json]');
let now=0;const model=new GimbalTelemetry(()=>now),ranges={};
for(const line of readFileSync(input,'utf8').trim().split('\n')){
 const e=JSON.parse(line);if(Number.isFinite(e.time))now=e.time*1000;
 model.consume(e);
 for(const [key,f] of Object.entries(model.fields)){
  if(f.at!==now||typeof f.value!=='number')continue;
  const r=ranges[key]??{min:f.value,max:f.value,samples:0};
  r.min=Math.min(r.min,f.value);r.max=Math.max(r.max,f.value);r.samples++;ranges[key]=r;
 }
}
const report={...model.snapshot(),ranges};
if(output)writeFileSync(output,JSON.stringify(report,null,2)+'\n');
console.log(JSON.stringify({counts:report.counts,ranges,thermalProtection:report.thermalProtection},null,2));
