import {readFileSync,writeFileSync,renameSync,mkdirSync} from 'node:fs';
import {dirname} from 'node:path';
import {catalog,performances,target} from './performance-catalog.mjs';

export const defaultTuning=Object.freeze({rollScale:1,pitchScale:1,offsetMs:0});
export function validateTuning(value) {
  if(!value||typeof value!=='object'||Array.isArray(value)||
    Object.keys(value).sort().join(',')!=='offsetMs,pitchScale,rollScale')throw Error('参数字段无效');
  for(const key of ['rollScale','pitchScale'])if(!Number.isFinite(value[key])||value[key]<0||value[key]>1)throw Error('幅度须在 0–100% 之间');
  if(!Number.isInteger(value.offsetMs)||Math.abs(value.offsetMs)>200)throw Error('早晚须在 -200–200 毫秒之间');
  return {...value};
}
export function tunedTarget(action,seconds,axis,tuning=defaultTuning) {
  const result=target(action,seconds+tuning.offsetMs/1000,axis);
  const scale=tuning[axis+'Scale'];
  return {angle:result.angle*scale,velocity:result.velocity*scale};
}
export class TuningStore {
  constructor(path) {
    this.path=path;this.values={};this.warning=null;
    if(!path)return;
    try {
      const saved=JSON.parse(readFileSync(path,'utf8'));
      if(saved.revision!==catalog.revision)throw Error('动作版本已变化，已恢复默认参数');
      for(const [id,value] of Object.entries(saved.actions))if(performances.has(id))this.values[id]=validateTuning(value);
    }catch(error){if(error.code!=='ENOENT'){this.values={};this.warning=error.message;}}
  }
  get(id){return {...(this.values[id]??defaultTuning)};}
  save(id,value) {
    if(!performances.has(id))throw Error('未知动作');
    const next={...this.values,[id]:validateTuning(value)};
    if(this.path){
      mkdirSync(dirname(this.path),{recursive:true,mode:0o700});
      const temporary=this.path+'.tmp';
      writeFileSync(temporary,JSON.stringify({revision:catalog.revision,actions:next},null,2)+'\n',{mode:0o600});
      renameSync(temporary,this.path);
    }
    this.values=next;this.warning=null;return this.get(id);
  }
}
