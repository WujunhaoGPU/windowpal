import {validPositionContext,positionBalanceTarget} from './position-balance.mjs';
import {screenRoll,balanceTarget} from './screen-balance.mjs';
import {validateMotionProfile} from './motion-profile.mjs';
import {randomUUID} from 'node:crypto';
import {catalog,performances,resolveAction,target} from './performance-catalog.mjs';
import {defaultTuning,validateTuning,tunedTarget} from './performance-tuning.mjs';
const clamp=(x,n)=>Math.max(-n,Math.min(n,x));
const axes=['roll','pitch'];

/** One lease, latest pose only, bounded motion, explicit physical stop acknowledgment.
 * Transport adapters are injected so tests exercise the real state machine without BLE.
 * ACK confirms a command, never tracking quality or physical settling.
 */
export class PerformanceDirector {
  constructor({sendPhone,sendDriver,now=()=>performance.now(),log=()=>{},getTuning=()=>defaultTuning,motionProfile=null}) {
    Object.assign(this,{sendPhone,sendDriver,now,log,getTuning});
    this.phase='connecting';this.bleReady=false;this.phone=false;this.seq=0;this.id='';
    this.pose=null;this.lastSample=-Infinity;this.requestIDs=new Set();this.pending=null;this.suite=[];
    this.motionProfile=motionProfile?validateMotionProfile(motionProfile):null;
    this.calibration=this.motionProfile??{};this.origin=null;this.last=null;this.velocity={roll:0,pitch:0};this.history=[];
  }
  status() {return {phase:this.phase,bleReady:this.bleReady,phone:this.phone,id:this.id,
    action:this.action?.id,revision:catalog.revision,last:this.last,queue:this.suite.length,
    poseAgeMs:this.now()-this.lastSample,calibration:this.calibration,tuning:this.tuning??defaultTuning};}
  attach() {this.phone=true;this.pose=null;this.lastSample=-Infinity;this.lastPhoneSeq=-1;this.previous=null;this.velocity={roll:0,pitch:0};this.origin=null;this.clockOffset=null;}
  detach() {this.phone=false;this.pose=null;this.origin=null;this.suite=[];this.pending=null;this.stop('phone disconnected',true);}
  driver(e) {
    if(['error','expired','rejected','exit'].includes(e.type)) {
      this.stop(e.message||e.type,true);this.bleReady=false;this.phase='fault';this.suite=[];this.pending=null;return;
    }
    if(e.type==='armed' && e.id===this.id && this.phase==='arming') {this.startPlayback();return;}
    if(e.type!=='stopped') return;
    if(this.phase==='connecting') {this.bleReady=true;this.phase='idle';return;}
    if(this.phase==='fault'&&e.id===this.id&&this.last) {this.last.stopConfirmed=true;this.log({type:'result',...this.last});return;}
    if(this.phase!=='stopping' || e.id!==this.id) return;
    this.bleReady=true;this.phase='idle';
    this.last={...this.last,stopConfirmed:true};this.log({type:'result',...this.last});
    const next=this.pending ?? this.suite.shift();this.pending=null;
    if(next) this.begin(next);
  }
  request(raw, requestID=randomUUID()) {
    const action=resolveAction(raw);
    if(this.requestIDs.has(requestID)) return {accepted:false,reason:'duplicate request'};
    if(action!=='all'&&!performances.has(action))return {accepted:false,reason:'unknown action'};
    if(!this.phone||!this.bleReady||this.phase==='fault'||!this.fresh(200))return {accepted:false,reason:'phone/BLE not ready or pose stale'};
    const needsMotion=action==='all'||performances.get(action).axes.length>0;
    if(needsMotion&&(!this.motionProfile||this.pose.orientation!==this.motionProfile.orientation))return {accepted:false,reason:'verified motion profile / mounting orientation required'};
    if((action==='all'||performances.get(action).screenBalance)&&screenRoll(this.pose)===null)return {accepted:false,reason:'screen gravity unavailable'};
    this.requestIDs.add(requestID);if(this.requestIDs.size>128)this.requestIDs.delete(this.requestIDs.values().next().value);
    this.suite=action==='all'?[...catalog.all]:[];
    const next=action==='all'?this.suite.shift():action;
    if(this.phase==='idle')this.begin(next);
    else {
      this.pending=next;
      // A direct touch/drag first stops at the current pose; do not chase a
      // recentering target while the user's finger is already moving the pet.
      if(['drag','put-down','touch-head','touch-body'].includes(next))this.stop('preempted',true);
      else this.cancel('preempted',false);
    }
    return {accepted:true,id:this.id,queued:!!this.pending};
  }
  begin(action) {
    if(!this.phone||!this.bleReady){this.pending=null;this.suite=[];return;}
    this.action=performances.get(action);this.id=randomUUID();this.seq=0;this.lastPhoneSeq=-1;
    // Freeze settings for this lease. Editing/saving never changes an active run.
    this.tuning=Object.freeze(validateTuning(this.getTuning(action)));
    this.pose=null;this.origin=null;this.entryOffsetMs=null;this.positionContext=null;this.previous=null;this.velocity={roll:0,pitch:0};this.progress=0;this.history=[];
    this.started=this.now();this.stageAt=this.started;this.stableSince=null;this.endReason=null;this.endFailed=false;this.lastLeaseRenewal=this.started;this.phase='preparing';
    this.sendPhone({op:'prepare',id:this.id,action,revision:catalog.revision});
    this.log({type:'prepare',id:this.id,action,tuning:this.tuning});
  }
  fresh(ms=150) {return this.pose && this.now()-this.lastSample<=ms && !this.pose.flat;}
  sample(s) {
    if(!s || s.type!=='pose' || !['time','sampleTime','roll','pitch','progress','targetRoll','targetPitch','seq','renderAge'].every(k=>Number.isFinite(s[k])) ||
       typeof s.flat!=='boolean' || !Number.isSafeInteger(s.seq) || s.time<s.sampleTime || s.time-s.sampleTime>.15 || s.progress<0) return false;
    if(!['idle','connecting'].includes(this.phase)&&s.id!==this.id)return false;
    if(s.seq<=this.lastPhoneSeq)return false;
    if(s.revision!==catalog.revision){this.stop('phone catalog mismatch',true);return false;}
    if(!['idle','connecting'].includes(this.phase)) {
      if(this.action.positionBalance && (!validPositionContext(s.positionContext) || this.positionContext && ["width","height","originX","dropX"].some(k=>s.positionContext[k]!==this.positionContext[k])))return false;
      const entry=s.entryOffsetMs??0;
      if(!Number.isFinite(entry)||(entry!==0&&entry!==this.action.approach?.endMs))return false;
      if(this.entryOffsetMs!==null&&this.entryOffsetMs!==undefined&&entry!==this.entryOffsetMs)return false;
    }
    // Phone and Mac monotonic clocks differ. Track the least observed offset,
    // then reject packets that accumulated in TCP relative to that baseline.
    const offset=this.now()-s.time*1000;
    this.clockOffset=Math.min(this.clockOffset??offset,offset);
    if(offset-this.clockOffset>200)return false;
    if(this.previous && s.id===this.previous.id) {
      const dt=s.time-this.previous.time;
      if(dt<=0)return false;
      for(const axis of axes)this.velocity[axis]=.5*this.velocity[axis]+.5*(s[axis]-this.previous[axis])/dt;
      if(this.phase==='playing' && (s.progress+1e-6<this.progress || s.progress-this.progress>dt+.2)) {
        this.stop('animation clock discontinuity',true);return false;
      }
    }
    this.lastPhoneSeq=s.seq;this.previous=s;this.pose=s;this.lastSample=this.now();return true;
  }
  speed(roll=0,pitch=0) {this.sendDriver({op:'speed',id:this.id,seq:this.seq++,roll:clamp(roll,500),pitch:clamp(pitch,400)});}
  startPlayback() {
    if(!this.fresh()||this.action.axes.length&&(!this.motionProfile||this.pose.orientation!==this.motionProfile.orientation))return this.stop('motion profile or fresh pose unavailable',true);
    // Software reference only: no movement to this pose, and no calibration pulse.
    this.entryOffsetMs=this.pose.entryOffsetMs??0;
    this.positionContext=this.action.positionBalance?Object.freeze({...this.pose.positionContext}):null;
    this.originScreenRoll=screenRoll(this.pose);
    if(this.action.screenBalance&&this.originScreenRoll===null)return this.stop('screen gravity unavailable',true);
    this.origin={roll:this.pose.roll,pitch:this.pose.pitch};
    this.phase='starting';this.stageAt=this.now();
    this.sendPhone({op:'play',id:this.id,action:this.action.id,entryOffsetMs:this.entryOffsetMs});
  }
  cancel(reason='cancelled',clearQueue=true) {
    if(clearQueue){this.pending=null;this.suite=[];}
    if(['idle','connecting','fault','stopping'].includes(this.phase)){if(this.phase==='idle')this.stop(reason,true);return;}
    this.stop(reason,true);
  }

  stop(reason,failed=false) {
    if(this.phase==='stopping'||this.phase==='fault')return;
    this.speed();this.sendDriver({op:'stop',id:this.id});this.sendPhone({op:'stop',id:this.id,keepPose:reason==='preempted'});
    const errors=this.history.map(x=>x.error);
    this.last={id:this.id,action:this.action?.id,tuning:this.tuning,reason,failed,stopConfirmed:false,samples:errors.length,
      rmsError:errors.length?Math.sqrt(errors.reduce((s,x)=>s+x*x,0)/errors.length):null,
      maxError:errors.length?Math.max(...errors.map(Math.abs)):null};
    this.phase='stopping';this.stageAt=this.now();
    if(failed&&!['preempted','cancelled'].includes(reason)){this.pending=null;this.suite=[];}
  }
  fault(reason) {this.stop(reason,true);if(this.last)this.last.faultReason=reason;this.bleReady=false;this.phase='fault';this.pending=null;this.suite=[];}
  tick() {
    const now=this.now();
    if(this.phase==='stopping'){if(now-this.stageAt>1500)this.fault('stop unconfirmed');return;}
    if(['idle','connecting','fault'].includes(this.phase))return;
    const held=this.phase==='playing'&&this.action.id==='drag'&&this.pose?.state==='holding';
    if(!held&&now-this.started>this.action.durationMs+18000)return this.stop('performance deadline',true);
    if(!this.pose){if(now-this.stageAt>2000)this.stop('no phone pose after prepare',true);return;}
    if(!this.fresh(600)||this.pose.flat||Math.abs(this.pose.roll-(this.origin?.roll??this.pose.roll))>22||Math.abs(this.pose.pitch-(this.origin?.pitch??this.pose.pitch))>15)return this.stop('pose stale or outside envelope',true);
    if(!this.fresh()){this.speed();return;}
    if(this.action.axes.length&&(!this.motionProfile||this.pose.orientation!==this.motionProfile.orientation))return this.stop('mounting orientation changed',true);
    if(this.action.screenBalance&&screenRoll(this.pose)===null)return this.stop('screen gravity unavailable',true);
    if(this.phase==='preparing') {
      this.sendDriver({op:'arm',id:this.id,durationMs:Math.min(90000,this.action.durationMs+18000)});
      this.phase='arming';this.stageAt=now;return;
    }
    if(this.phase==='arming'){if(now-this.stageAt>1000)this.stop('arm ACK missing',true);return;}
    if(this.phase==='starting') {
      this.speed();
      if(this.pose.activity===this.action.id && this.pose.renderAge<.2 && this.pose.progress>=this.entryOffsetMs/1000 && this.pose.progress<=this.entryOffsetMs/1000+.25){this.phase='playing';this.stageAt=now;this.progress=this.pose.progress;this.lastDesired={roll:0,pitch:0};this.lastControlTime=now;}
      else if(now-this.stageAt>2000)this.stop('phone did not start animation',true);
      return;
    }
    if(this.phase==='playing') {
      if(this.pose.renderAge>.25)return this.stop('phone renderer stalled',true);
      if(this.pose.activity!==this.action.id)return this.stop('animation interrupted',true);
      if(this.action.id==='drag'&&now-this.lastLeaseRenewal>10000) {
        // Only a fresh rendered touch can keep this zero-motion lease alive.
        this.sendDriver({op:'renew',id:this.id,durationMs:30000});this.lastLeaseRenewal=now;
      }
      if(this.pose.state==='finished') {
        if(this.pose.progress*1000+50<this.action.durationMs)return this.stop('premature completion',true);
        this.stop('completed',false);return;
      }
      if(this.pose.progress*1000>this.action.durationMs+500)return this.stop('missing animation completion',true);
      this.progress=this.pose.progress;
      const commands={roll:0,pitch:0};
      const dt=Math.max(.025,(now-this.lastControlTime)/1000);
      for(const axis of this.action.axes) {
        const source=target(this.action,this.progress,axis),actual=this.pose[axis]-this.origin[axis];
        const claimed=this.pose[axis==='roll'?'targetRoll':'targetPitch'];
        if(Math.abs(claimed-source.angle)>.05)return this.stop('phone timeline mismatch',true);
        const predictTime=this.progress+(now-this.lastSample)/1000+.10;
        const adjust=(t,r)=>axis==='roll'&&this.action.positionBalance
          ? positionBalanceTarget(this.action,t,this.positionContext,this.originScreenRoll,this.entryOffsetMs,this.tuning)
          : axis==='roll'&&this.action.screenBalance&&this.entryOffsetMs>0
          ? {angle:r.angle-tunedTarget(this.action,this.entryOffsetMs/1000,axis,this.tuning).angle,velocity:r.velocity}
          : axis==='roll'?balanceTarget(this.action,t+this.tuning.offsetMs/1000,r,this.originScreenRoll):r;
        const current=adjust(this.progress,tunedTarget(this.action,this.progress,axis,this.tuning));
        const predicted=adjust(predictTime,tunedTarget(this.action,predictTime,axis,this.tuning));
        const ff=(predicted.angle-this.lastDesired[axis])/dt;this.lastDesired[axis]=predicted.angle;
        let v=(this.action.id==='happy'?predicted.velocity*.95:ff)+(current.angle-actual)*1.5-this.velocity[axis]*.1;
        const limit=axis==='roll'?(this.action.screenBalance?.limitDeg??(this.action.id==='happy'?10.8:6)):3.5;
        const braking=(axis==='roll'&&this.action.screenBalance?screenRoll(this.pose):actual)+this.velocity[axis]*.12;
        if((braking>limit&&v>0)||(braking< -limit&&v<0))v=0;
        const m=this.calibration[axis];commands[axis]=clamp(v*m.gain*m.sign,axis==='roll'?500:400);
        const record={type:'tracking',id:this.id,action:this.action.id,axis,t:this.progress,source:source.angle,target:current.angle,actual,error:current.angle-actual,raw:commands[axis]};
        this.history.push(record);this.log(record);
      }
      this.lastControlTime=now;this.speed(commands.roll,commands.pitch);
    }
  }
}
