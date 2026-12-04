// Screen-facing gravity angle; not the OM6 camera-facing yaw convention.
export function screenRoll(pose) {
  const g=pose?.gravity;
  if(!g||!['x','y','z'].every(k=>Number.isFinite(g[k]))||Math.abs(Math.hypot(g.x,g.y,g.z)-1)>.05||Math.hypot(g.x,g.y)<.3||!['landscapeLeft','landscapeRight'].includes(pose.orientation))return null;
  const sign=pose.orientation==='landscapeLeft'?1:-1;
  return Math.atan2(sign*g.y,sign*g.x)*180/Math.PI;
}
export function balanceTarget(action,seconds,result,originScreenRoll) {
  const b=action.screenBalance;
  if(!b)return result;
  const u=Math.max(0,Math.min(1,(seconds*1000-b.startMs)/b.durationMs));
  const weight=u*u*(3-2*u),velocity=u>0&&u<1?6*u*(1-u)*1000/b.durationMs:0;
  // Transition from actual starting tilt to the absolute side target. Repeated
  // right walks/peeks therefore stay at +8/+10 instead of adding another +8.
  return {angle:result.angle-originScreenRoll*weight,velocity:result.velocity-originScreenRoll*velocity};
}
