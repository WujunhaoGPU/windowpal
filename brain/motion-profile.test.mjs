import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {loadMotionProfile,validateMotionProfile,readMotionProfileForStartup} from './motion-profile.mjs';
const valid={version:1,orientation:'landscapeRight',roll:{gain:11.3,sign:1},pitch:{gain:11.2,sign:1}};
test('profile loading fails closed for wrong device, invalid gains and missing file',()=>{
 const dir=mkdtempSync(join(tmpdir(),'motion-profile-'));try{
 const path=join(dir,'profile.json');assert.throws(()=>loadMotionProfile(path,'a'));
 writeFileSync(path,JSON.stringify({...valid,deviceHash:createHash('sha256').update('a').digest('hex')}));
 assert.equal(loadMotionProfile(path,'a').roll.gain,11.3);assert.throws(()=>loadMotionProfile(path,'b'));
 for(const p of [null,{...valid,orientation:'portrait'},{...valid,roll:{gain:100,sign:1}},{...valid,pitch:{gain:10,sign:0}}])assert.throws(()=>validateMotionProfile(p));
 }finally{rmSync(dir,{recursive:true,force:true});}
});

test('startup keeps stationary service available without a usable profile',()=>{
 const dir=mkdtempSync(join(tmpdir(),'motion-startup-'));try{
 const path=join(dir,'profile.json');
 assert.deepEqual(readMotionProfileForStartup(path,'a'),{profile:null,warning:'verified motion profile missing'});
 writeFileSync(path,'invalid JSON');assert.equal(readMotionProfileForStartup(path,'a').profile,null);
 writeFileSync(path,JSON.stringify({...valid,deviceHash:createHash('sha256').update('b').digest('hex')}));
 assert.equal(readMotionProfileForStartup(path,'a').profile,null);
 assert.equal(readMotionProfileForStartup(path,'b').profile.roll.gain,11.3);
 }finally{rmSync(dir,{recursive:true,force:true});}
});
