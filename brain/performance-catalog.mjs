import {readFileSync} from 'node:fs';
export const catalog = JSON.parse(readFileSync(new URL('../phone/Resources/VPet/performances.json', import.meta.url)));
export const performances = new Map(catalog.actions.map(a => [a.id,a]));
export const resolveAction = id => ({rope:'ropeSkipping', 'rope-skipping':'ropeSkipping', pat:'touch-head', touch:'touch-head', walkLeft:'walk-left', walkRight:'walk-right', climb:'climb-left'}[id] ?? id);
export function track(points, ms) {
  if(ms < points[0][0]) return {angle:points[0][1],velocity:0};
  for(let i=1;i<points.length;i++) {
    if(ms < points[i][0]) {
      const [t0,a0]=points[i-1], [t1,a1]=points[i];
      return {angle:a0+(a1-a0)*(ms-t0)/(t1-t0),velocity:1000*(a1-a0)/(t1-t0)};
    }
  }
  return {angle:points.at(-1)[1],velocity:0};
}
export function target(action, seconds, axis) {
  if(!action || !Number.isFinite(seconds) || seconds<0) return {angle:0,velocity:0};
  if(seconds*1000>=action.durationMs)return {angle:action.screenBalance&&axis==='roll'?action.roll.at(-1)[1]:0,velocity:0};
  const ms=seconds*1000;
  let {angle,velocity}=track(action[axis],ms);
  for(const e of action.events) {
    if(e.axis!==axis || ms<e.atMs || ms>=e.atMs+e.durationMs) continue;
    const t=ms-e.atMs, rising=t<e.peakMs;
    const u=rising?t/e.peakMs:1-(t-e.peakMs)/(e.durationMs-e.peakMs);
    angle+=e.amplitude*u*u*(3-2*u);
    velocity+=e.amplitude*6*u*(1-u)*1000/(rising?e.peakMs:-(e.durationMs-e.peakMs));
  }
  return {angle,velocity};
}
