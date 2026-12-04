import {quaternionAttitude} from './om6-attitude.mjs';
// Observed OM6 payload shapes only. Candidate fields never authorize motion.
// Layout provenance and empirical validation: docs/OM6_TELEMETRY.md.
export function decodeOM6Push(e) {
  const b=Buffer.from(e.payload,'hex'), out={};
  if(b.length!==e.length)return out;
  const field=(name,value,unit,source,quality='candidate')=>{out[name]={value,unit,source,quality,raw:e.payload};};
  if(e.sender===7&&e.senderIndex===1&&e.flags===64){
    if(e.set===4&&e.command===0x57&&b.length===8){
      const horizontal=b.readInt16LE(0),vertical=b.readInt16LE(2);
      if(Math.abs(horizontal)<=660&&Math.abs(vertical)<=660)
        field('stick',{horizontal,vertical,active:horizontal!==0||vertical!==0},'raw','OM6 manual left/right/up/down capture; positive right/up','observed');
    }
    if(e.set===5&&e.command===6&&b.length===40){
      const voltage=b.readUInt16LE(1),cells=[b.readUInt16LE(16),b.readUInt16LE(18)],kelvinTenths=b.readUInt16LE(32);
      // Two plausible cell voltages and matching pack voltage qualify this layout.
      if(cells.every(v=>v>=2500&&v<=4500)&&Math.abs(cells[0]+cells[1]-voltage)<250){
        const source='DUML 05/06 legacy battery layout; OM6 reference reading pending';
        if(b[0]<=100)field('batteryRawPercent',b[0],'%',source);
        field('batteryVoltage',voltage,'mV',source);field('batteryCellVoltages',cells,'mV',source);
        const temp=kelvinTenths/10-273.15;
        if(temp>=-40&&temp<=100)field('batteryTemperature',Math.round(temp*100)/100,'C',source);
        // Zero capacity/current slots on this model are not confirmed measurements.
      }
    }
  }
  if(e.sender!==4||e.senderIndex!==0||e.set!==4||e.flags!==0)return out;
  if(e.command===5&&b.length===49){
    const angles={pitch:b.readInt16LE(0)/10,roll:b.readInt16LE(2)/10,yaw:b.readInt16LE(4)/10};
    if(Object.values(angles).every(v=>Math.abs(v)<=180))field('gimbalEuler',angles,'deg','DUML 04/05 legacy axes; yaw/pitch correlate with manual joystick; screen roll unvalidated');
    const q=Array.from({length:4},(_,i)=>b.readFloatLE(24+4*i));
    const norm=Math.hypot(...q);
    if(q.every(Number.isFinite)&&Math.abs(norm-1)<0.005){
      field('gimbalQuaternion',{components:q,norm,order:'wxyz',convention:'Hamilton; empirically validated mapping'},null,'OM6 49-byte push offset24');
      field('gimbalAttitude',quaternionAttitude(q),'deg','OM6 quaternion only; yaw/pitch joystick and roll tilt captures; reference heading arbitrary','observed');
    }
  }
  if(e.command===0x27&&b.length===5)field('gimbalProtection',{
    rollLocked:!!(b[0]&1),pitchLocked:!!(b[0]&2),yawLocked:!!(b[0]&4),
    motorProtected:!!(b[1]&4),jointLockAfterStartup:!!(b[1]&1),jointLockDuringStartup:!!(b[1]&2),
    yawLimit:!!(b[1]&32),phoneOut:!!(b[3]&1)
  },null,'DUML 04/27 legacy bit definitions; OM6 fault injection NOT performed');
  if(e.command===0x1c&&b.length===1)field('gimbalTypeCode',b[0],null,'OM6 raw model code','observed');
  return out;
}
