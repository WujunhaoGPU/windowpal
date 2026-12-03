// Original Happy frame boundaries in seconds. Continuous interpolation is for
// the physical motor only; the phone keeps the original held PNG frames.
const times=[0,.125,.25,.375,.5,.625,.875,1,1.125,1.25,1.375,1.5,1.625,1.875];
const angles=[0,5.44,10.4,10.4,5.44,0,-2.27,-7.78,-9.42,-9.42,-9.42,-2.27,0,0];
export function happyCurve(seconds) {
  if(!Number.isFinite(seconds)||seconds<0||seconds>=5.625)return {angle:0,velocity:0};
  const t=seconds%1.875;
  const index=times.findIndex((v,i)=>i>0&&t<v)-1;
  const dt=times[index+1]-times[index];
  const velocity=(angles[index+1]-angles[index])/dt;
  return {angle:angles[index]+velocity*(t-times[index]),velocity};
}
export function ropeCurve(seconds) {
  let angle=0,velocity=0;
  for(const landing of [1.125,1.75,2.25,2.625,3.25,3.75,4.125,4.75,5.625]){
    const t=(seconds-landing)/.3;if(t<0||t>1)continue;
    const u=t<.4?t/.4:(1-t)/.6;
    angle=3*u*u*(3-2*u);
    velocity=18*u*(1-u)/(t<.4?.12:-.18);
  }
  return {angle,velocity};
}
