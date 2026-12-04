import {catalog} from './performance-catalog.mjs';
import {tunedTarget} from './performance-tuning.mjs';
const clamp=(x,lo,hi)=>Math.max(lo,Math.min(hi,x));
const smooth=x=>{const u=clamp(x,0,1);return u*u*(3-2*u);};
export function validPositionContext(c) {
  return !!c && ['width','height','originX','dropX'].every(k=>Number.isFinite(c[k])) &&
    c.width>=200 && c.width<=3000 && c.height>=100 && c.height<=c.width*.9 &&
    c.originX>=-c.height && c.originX<=c.width+c.height && c.dropX>=0 && c.dropX<=1;
}
export function anchorX(name,c) {
  if(name==='current')return c.originX;
  const a=catalog.anchors[name];
  return (name==='drop-ground'?c.dropX:a[0])*c.width-(a[2]-500)*c.height/1000;
}
export function positionLoad(x,c) {
  // The two standing foot anchors define the usable floor, not PNG alpha bounds.
  const edge=anchorX('right-ground',c)-c.width/2;
  return 8*clamp((x-c.width/2)/edge,-1,1);
}
/** Absolute screen tilt from shared stage timing and frozen native geometry.
 * The landing pitch impulse remains in the original independent pitch track.
 */
export function positionBalanceTarget(action,seconds,c,originScreen,entryMs,tuning) {
  const blocks=action.positionBalance;
  function absolute(t) {
    const ms=Math.max(0,t*1000+tuning.offsetMs),first=blocks[0];
    const block=blocks.findLast(b=>b.startMs<=ms);
    const source=at=>tunedTarget(action,at,'roll',tuning).angle;
    if(!block)return originScreen;
    if(block.kind==='walk') {
      if(ms<block.startMs+block.durationMs) {
        const u=smooth((ms-block.startMs)/block.durationMs);
        const from=positionLoad(anchorX(block.start,c),c)*tuning.rollScale;
        const to=positionLoad(anchorX(block.end,c),c)*tuning.rollScale;
        const start=block===first?originScreen:from;
        return start+(to-start)*u;
      }
      return source(t);
    }
    const before=blocks.some(b=>b.kind==='walk'&&b.startMs<block.startMs)
      ? source((block.startMs-tuning.offsetMs)/1000) : originScreen;
    const to=positionLoad(anchorX(block.end,c),c)*tuning.rollScale;
    // Pressing down is brisk; lifting the loaded side back up stays gentle.
    const unloading=before*to>=0 && Math.abs(to)<Math.abs(before);
    const duration=unloading?(block.recoveryMs??block.durationMs):block.durationMs;
    return before+(to-before)*smooth((ms-block.startMs)/duration);
  }
  function relative(t) {
    const desired=absolute(t);
    // Starting at an already reached edge never causes a target discontinuity.
    const blend=entryMs>0?smooth((t*1000-entryMs)/400):1;
    return (desired-originScreen)*blend;
  }
  const angle=relative(seconds),epsilon=.001;
  return {angle,velocity:(relative(seconds+epsilon)-relative(seconds-epsilon))/(2*epsilon)};
}
