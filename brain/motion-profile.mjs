import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
export function validateMotionProfile(p) {
  if(!p||p.version!==1||!['landscapeLeft','landscapeRight'].includes(p.orientation))throw Error('Missing verified motion profile');
  for(const axis of ['roll','pitch'])if(!p[axis]||![1,-1].includes(p[axis].sign)||!Number.isFinite(p[axis].gain)||p[axis].gain<5||p[axis].gain>25)throw Error('Invalid motion profile axis');
  return Object.freeze({version:1,orientation:p.orientation,roll:Object.freeze({...p.roll}),pitch:Object.freeze({...p.pitch})});
}
export function loadMotionProfile(path,device) {
  const p=JSON.parse(readFileSync(path,'utf8'));
  if(p.deviceHash!==createHash('sha256').update(device.trim()).digest('hex'))throw Error('Motion profile belongs to another OM6');
  return validateMotionProfile(p);
}

export function readMotionProfileForStartup(path,device) {
  try {return {profile:loadMotionProfile(path,device),warning:null};}
  catch(error){return {profile:null,warning:error.code==='ENOENT'?'verified motion profile missing':error.message};}
}
