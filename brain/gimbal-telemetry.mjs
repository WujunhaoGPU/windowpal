import {screenTiltFromAttitude} from './om6-attitude.mjs';
import {decodeOM6Push} from './om6-push-decoder.mjs';
const names=['position','temperature','abnormal','battery','gimbal-type','stick','handle'];
const labels={'4:2':'position','4:5':'position-push','4:69':'temperature','4:39':'abnormal','5:6':'battery','4:51':'battery-push','4:28':'gimbal-type','4:87':'stick','4:54':'handle','4:48':'calibration'};
export class GimbalTelemetry {
  constructor(now=()=>performance.now(),{screenRollOffsetDeg=null}={}) {this.screenRollOffsetDeg=screenRollOffsetDeg;this.now=now;this.connected=false;this.queries={};this.fields={};this.packets=[];this.counts={};this.lastPacket=null;this.phoneConnected=false;}
  consume(e) {
    const at=this.now();
    if(e.type==='telemetry-ready'||e.type==='stopped')this.connected=true;
    if(['error','exit'].includes(e.type)){this.connected=false;return;}
    if(e.type==='telemetry-query'&&names.includes(e.name)){this.queries[e.name]={...e,at};return;}
    if(e.type==='telemetry-rssi'&&Number.isFinite(e.dbm)&&e.dbm>=-127&&e.dbm<=0){this.fields.rssi={value:e.dbm,unit:'dBm',at,quality:'measured',source:'CoreBluetooth'};return;}
    if(e.type==='telemetry-battery'&&Number.isInteger(e.percent)&&e.percent>=0&&e.percent<=100){this.fields.battery={value:e.percent,unit:'%',at,quality:'measured',source:'GATT 180F/2A19'};return;}
    if(e.type!=='telemetry-packet'||![e.set,e.command,e.sender,e.receiver,e.flags,e.seq,e.length].every(Number.isInteger)||
       ![4,5,14].includes(e.set)||e.receiver!==2||!Number.isInteger(e.senderIndex)||
       typeof e.payload!=='string'||e.payload.length>256||!/^([0-9a-f]{2})*$/.test(e.payload)||e.length<e.payload.length/2)return;
    this.connected=true;this.lastPacket=at;
    const key=`${e.set}:${e.command}`,name=labels[key]??key;
    this.counts[name]=(this.counts[name]??0)+1;
    this.packets.push({at,name,...e});if(this.packets.length>256)this.packets.shift();
    if(e.query&&names.includes(e.query))this.queries[e.query]={state:'responded',at,length:e.length};
    // A matching reply proves transport only. Short ACK/error responses are not
    // zero-degree poses or zero-degree temperatures. No unverified motor data
    // enters motion control or automatic thermal policy.
    const data=Buffer.from(e.payload,'hex');
    const decoded=decodeOM6Push(e);
    for(const [key,field] of Object.entries(decoded))this.fields[key]={...field,at};
    if(decoded.gimbalAttitude&&Number.isFinite(this.screenRollOffsetDeg))this.fields.gimbalScreenTilt={
      value:screenTiltFromAttitude(decoded.gimbalAttitude.value,this.screenRollOffsetDeg),unit:'deg',at,quality:'observed',
      source:'OM6 quaternion; explicit mounting offset, no phone angle input',mountingOffsetDeg:this.screenRollOffsetDeg,
      requiresMountingVerification:true};
    if(e.sender!==4||e.senderIndex!==0)return;
    if(key==='4:2'&&e.query==='position'&&e.length===6&&data.length===6){
      const value={yaw:data.readInt16LE(0)/10,roll:data.readInt16LE(2)/10,pitch:data.readInt16LE(4)/10};
      if(Object.values(value).every(v=>Math.abs(v)<=360))this.fields.position={value,unit:'deg',at,quality:'candidate',source:'DUML 04/02; upstream layout, OM6 validation pending'};
    }
    if(key==='5:6'&&e.query==='battery'&&e.length===1&&data[0]<=100&&this.fields.battery?.source!=='GATT 180F/2A19')
      this.fields.battery={value:data[0],unit:'%',at,quality:'candidate',source:'DUML 05/06; single-byte layout requires OM6 validation'};
    if(name==='temperature')this.fields.temperature={value:null,at,quality:'unparsed',source:'DUML 04/45',raw:e.payload};
    if(['abnormal','stick','handle','gimbal-type','position-push','battery-push','calibration'].includes(name))
      this.fields[name]={value:null,at,quality:'unparsed',source:`DUML ${key}`,raw:e.payload};
  }
  phoneState(connected) {this.phoneConnected=connected;}
  consumePhone(s) {
    // Called only after the director accepts sequence, age, revision and lease.
    const g=s.gravity;
    if(!g||!['x','y','z'].every(k=>Number.isFinite(g[k]))||Math.abs(Math.hypot(g.x,g.y,g.z)-1)>.05)return;
    if(!['landscapeLeft','landscapeRight'].includes(s.orientation))return;
    this.phoneConnected=true;
    const sign=s.orientation==='landscapeLeft'?1:-1;
    const screenDown=sign*g.x,screenRight=sign*g.y;
    const observable=Math.hypot(screenDown,screenRight)>.3;
    this.fields.screenTilt={value:observable?Math.atan2(screenRight,screenDown)*180/Math.PI:null,
      unit:'deg',at:this.now(),quality:'measured',source:'iPhone CoreMotion gravity + interface orientation',
      orientation:s.orientation,gravity:g,observable,positiveDirection:'screen right edge down',
      physicalValidation:'pending'};
  }
  snapshot(includeRaw=false) {
    const now=this.now(),fields={};
    for(const key of ['position','temperature','battery','rssi','abnormal','stick','handle','gimbal-type','position-push','battery-push','calibration','gimbalAttitude','gimbalScreenTilt','screenTilt','gimbalEuler','gimbalQuaternion','gimbalProtection','gimbalTypeCode','batteryRawPercent','batteryVoltage','batteryCellVoltages','batteryTemperature','motorCurrent','motorLoad','mechanicalMargin','mode','motorEnabled','overload']){
      const field=this.fields[key];const ageMs=field?Math.max(0,now-field.at):null;
      fields[key]=field?{...field,ageMs,stale:!(key==='screenTilt'?this.phoneConnected:this.connected)||ageMs>({screenTilt:500,stick:500,position:3000,gimbalAttitude:3000,gimbalScreenTilt:3000,gimbalEuler:3000,gimbalQuaternion:3000}[key]??15000)}:{value:null,quality:'unknown',ageMs:null,stale:true};
    }
    return {connected:this.connected,fields,queries:this.queries,counts:this.counts,lastPacketAgeMs:this.lastPacket===null?null:now-this.lastPacket,
      thermalProtection:{available:false,reason:'OM6 motor temperature and protection flags have not yet been validated'},...(includeRaw?{packets:this.packets}: {})};
  }
}
