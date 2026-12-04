// Hamilton scalar-first, active body-to-reference rotation, ZYX Euler angles.
// Empirical OM6 axis evidence: docs/OM6_TELEMETRY.md. Yaw is not compass north.
export function quaternionAttitude(q) {
  if(!Array.isArray(q)||q.length!==4||!q.every(Number.isFinite))return null;
  const norm=Math.hypot(...q);
  if(Math.abs(norm-1)>.005)return null;
  const [w,x,y,z]=q.map(v=>v/norm),degrees=180/Math.PI;
  const down=[2*(x*z-w*y),2*(y*z+w*x),1-2*(x*x+y*y)];
  const horizontal=Math.hypot(down[1],down[2]);
  return {
    roll:horizontal>1e-6?Math.atan2(down[1],down[2])*degrees:null,
    pitch:Math.asin(Math.max(-1,Math.min(1,-down[0])))*degrees,
    yaw:horizontal>1e-6?Math.atan2(2*(w*z+x*y),1-2*(y*y+z*z))*degrees:null,
    gravityBody:down,nearSingularity:horizontal<.05,
    convention:'Hamilton wxyz; active body-to-reference; ZYX',
  };
}
export function screenTiltFromAttitude(attitude,offsetDeg) {
  // Explicit mounting offset only; no implicit pose reset or phone angle fallback.
  if(!attitude||attitude.nearSingularity||!Number.isFinite(attitude.roll)||!Number.isFinite(offsetDeg))return null;
  const a=(attitude.roll-offsetDeg)*Math.PI/180;
  return Math.atan2(Math.sin(a),Math.cos(a))*180/Math.PI;
}
