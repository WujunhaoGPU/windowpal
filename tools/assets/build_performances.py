#!/usr/bin/env python3
"""Compile reviewed source clips into the ONE phone/Mac performance contract.

Durations are read from the pinned PNG manifest, never retyped in a player.
Positions use reviewed source-canvas contact points (not alpha bounding boxes).
"""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACK = ROOT / 'phone/Resources/VPet'


def build():
    manifest = json.loads((PACK / 'manifest.json').read_text())
    clips = {(c['id'], c['phase']): c for c in manifest['clips']}
    anchors = {
        'center': [0.5, 0, 500, 970], 'current': [0.5, 0, 500, 970],
        'left-ground': [0, 0, 160, 970], 'right-ground': [1, 0, 840, 970],
        'left-wall-low': [0, 0, 290, 970], 'right-wall-low': [1, 0, 630, 970],
        'left-wall-high': [0, 0.16, 290, 970], 'right-wall-high': [1, 0.16, 630, 970],
        'top-left': [0.25, 1, 500, 280], 'top-right': [0.75, 1, 500, 280],
        'left-hidden': [0, 0, 1000, 970], 'right-hidden': [1, 0, 0, 970],
        'left-landing': [0, 0, 0, 970], 'right-landing': [1, 0, 1000, 970],
        'left-air-floor': [0, 0, 0, 660], 'right-air-floor': [1, 0, 1000, 660],
        'left-peek': [0.05, 0, 438, 970], 'right-peek': [0.95, 0, 562, 970],
        'lifted': [0.5, 0.7, 580, 256], 'drag': [0.5, 0.7, 580, 256],
        'drop-ground': [0.5, 0, 500, 970],
    }
    actions = []
    def action(id, label, group, axes=(), strategy='track'):
        a = dict(id=id, label=label, group=group, axes=list(axes), strategy=strategy,
                 stages=[], events=[], roll=[[0, 0]], pitch=[[0, 0]])
        actions.append(a)
        return a
    def stage(a, asset, phase, start='current', end=None, repeat=1, ease='smooth'):
        c = clips[(asset, phase)]
        ms = sum(f['durationMs'] for f in c['frames']) * repeat
        at = sum(x['durationMs'] for x in a['stages'])
        segment=dict(asset=asset, phase=phase, repeat=repeat, atMs=at,
                     durationMs=ms, start=start, end=end or start, easing=ease)
        # Reviewed support baselines; never re-center individual alpha bounds.
        if asset=='clean': segment['floorBaseline']=[1000,1000]
        if asset=='squat': segment['floorBaseline']=[976,976]
        if asset=='water': segment['floorBaseline']={'start':[970,944],'loop':[944,944],'end':[944,970]}[phase]
        a['stages'].append(segment)
        return at, ms
    def point(a, axis, ms, value):
        a[axis].append([ms, value])
    def impulse(a, ms, kind='landing', amplitude=3):
        a['events'].append(dict(atMs=ms, kind=kind, axis='pitch', amplitude=amplitude,
                                durationMs=300, peakMs=120))
    def walk(a, side, fast=False, start='current', balance=False, destination=None):
        asset=('walk-fast-' if fast else 'walk-')+side
        dest=destination or side+'-ground'
        if start==dest: return  # Already at this edge within a compound performance.
        first=not a['stages']
        at,_=stage(a,asset,'start',start)
        begin,ms=stage(a,asset,'loop',start,dest,repeat=2 if fast else 3)
        stage(a,asset,'end',dest)
        if first:
            a['approach']={'anchor':dest,'endMs':sum(s['durationMs'] for s in a['stages'])}
        sign=-1 if side=='left' else 1
        point(a,'roll',begin,0)
        if balance:
            a.setdefault('positionBalance',[]).append(dict(kind='walk',startMs=begin,durationMs=ms,start=start,end=dest))
            a['screenBalance']={'startMs':begin,'durationMs':ms,'limitDeg':10.8}
            for i in range(1,33):
                u=i/32;point(a,'roll',begin+ms*u,(0 if dest=='center' else sign*8)*u*u*(3-2*u))
        else: point(a,'roll',begin+ms,sign*1.5)
        point(a,'roll',sum(s['durationMs'] for s in a['stages']),(0 if dest=='center' else sign*8) if balance else 0)
    def landing(a, hit, duration, ground):
        a.setdefault('positionBalance',[]).append(dict(kind='landing',startMs=hit,durationMs=min(250,duration),recoveryMs=min(600,duration),start=ground,end=ground))
        a.setdefault('screenBalance',dict(startMs=hit,durationMs=min(250,duration),limitDeg=10.8))
        if 'roll' not in a['axes']: a['axes'].insert(0,'roll')
    def fall(a, side, start):
        asset='fall-'+side;ground=side+'-landing'
        stage(a,asset,'start',start)
        at,ms=stage(a,asset,'loop',start,side+'-air-floor',ease='fall')
        hit=at+ms
        _,settle=stage(a,asset,'end',ground)
        landing(a,hit,settle,ground);impulse(a,hit)
    def wall(a,side,start='current',release=True):
        walk(a,side,start=start,balance=True)
        ground=side+'-ground';low=side+'-wall-low';high=side+'-wall-high'
        stage(a,'climb-'+side,'start',ground,low)
        at,ms=stage(a,'climb-'+side,'loop',low,high,repeat=2,ease='linear')
        point(a,'roll',at,(-1 if side=='left' else 1)*8);point(a,'roll',at+ms,(-1 if side=='left' else 1)*5)
        if release: fall(a,side,high)
    def hide(a,side,start='current',playful=False):
        walk(a,side,start=start,balance=True)
        main='hide-'+side+'-main';rise='hide-'+side+'-rise'
        hidden=side+'-hidden';peek=side+'-peek';ground=side+'-ground'
        stage(a,main,'start',ground,hidden)
        stage(a,main,'loop',hidden,repeat=2)
        at,ms=stage(a,rise,'start',hidden,peek)
        point(a,'pitch',at,0);point(a,'pitch',at+ms,-2)
        if playful:
            point(a,'roll',at,8);point(a,'roll',at+ms,10)
        stage(a,rise,'loop',peek)
        at,ms=stage(a,rise,'end',peek,hidden)
        point(a,'pitch',at,-2);point(a,'pitch',at+ms,0)
        if playful:
            point(a,'roll',at,10);point(a,'roll',at+ms,8)
        stage(a,main,'loop',hidden)
        stage(a,main,'end',hidden,ground)
    for side in ['left','right']:
        a=action('climb-'+side,'左侧爬墙' if side=='left' else '右侧爬墙',1,['roll','pitch']);wall(a,side)
        a=action('climb-top-'+side,'顶部向左' if side=='left' else '顶部向右',2,['roll','pitch'])
        other='right' if side=='left' else 'left'
        wall(a,other,release=False)
        begin=other+'-wall-high';near='top-'+other;far='top-'+side
        stage(a,'climb-top-'+side,'start',begin,near)
        at,ms=stage(a,'climb-top-'+side,'loop',near,far,repeat=3,ease='linear')
        point(a,'roll',at,3 if other=='right' else -3);point(a,'roll',at+ms,-3 if side=='left' else 3)
        stage(a,'climb-top-'+side,'end',far)
        fall(a,side,far)
        a=action('fall-'+side,'左侧下落' if side=='left' else '右侧下落',3,['roll','pitch'])
        # Reach the edge with original climbing poses before falling; no teleport.
        wall(a,side)
        for fast in [False,True]:
            id=('walk-fast-' if fast else 'walk-')+side
            a=action(id,('向左' if side=='left' else '向右')+('快走' if fast else '走路'),4,['roll'])
            walk(a,side,fast,balance=True)
        a=action('hide-'+side,'左侧躲藏探出' if side=='left' else '右侧躲藏探出',5,['roll','pitch']);hide(a,side,playful=side=='right')
    a=action('walk-center','走回中央',4,['roll'])
    walk(a,'right',balance=True,destination='center')
    a=action('ropeSkipping','跳绳',6,['pitch'])
    stage(a,'rope-skipping','start');stage(a,'rope-skipping','loop',repeat=3);stage(a,'rope-skipping','end')
    for ms in [1125,1750,2250,2625,3250,3750,4125,4750,5625]:impulse(a,ms)
    a=action('squat','蹲坐与起身',7,['pitch'])
    _,ms=stage(a,'squat','start');point(a,'pitch',ms,2)
    stage(a,'squat','loop')
    at,ms=stage(a,'squat','end');point(a,'pitch',at,2);point(a,'pitch',at+ms,0)
    a=action('clean','擦玻璃',8,['pitch'],'events')
    # Real WorkClean is a cloth wiping glass, not a broom. Feet remain planted
    # during wipes; walk between positions, rather than sliding standing feet.
    stage(a,'clean','start');at,ms=stage(a,'clean','loop',repeat=3)
    impulse(a,at+500,'effort',0.8);stage(a,'clean','end')
    walk(a,'right')
    a['roll'] = [[0, 0]]  # Wiping stays still, including repositioning.
    stage(a,'clean','start','right-ground');stage(a,'clean','loop','right-ground',repeat=2);stage(a,'clean','end','right-ground')
    for id,label in [('water','玩水'),('bubbles','吹泡泡')]:
        a=action(id,label,9,[],'hold')
        stage(a,id,'start');at,ms=stage(a,id,'loop',repeat=2);stage(a,id,'end')
        # Only boundary interaction overlays. Original pool/water/bubbles remain.
        for t in range(at+500,at+ms,1000):a['events'].append(dict(atMs=t,kind='edge-bubble' if id=='bubbles' else 'glass-drop'))
    for id,asset,label,axis,angle in [('touch-head','pat','摸头','roll',2.5),('touch-body','touch-body','摸身体','pitch',-2)]:
        a=action(id,label,10,[axis]);_,ms=stage(a,asset,'start');point(a,axis,ms,angle)
        at,ms=stage(a,asset,'loop');point(a,axis,at+ms,angle)
        at,ms=stage(a,asset,'end');point(a,axis,at+ms,0)
    a=action('lift','提起与放下',11,['pitch'])
    stage(a,'raised','start','current','lifted');stage(a,'raised','loop','lifted')
    at,ms=stage(a,'raised-moving','single','lifted','drop-ground',ease='fall');impulse(a,at+ms)
    _,settle=stage(a,'raised','end','drop-ground');landing(a,at+ms,settle,'drop-ground')
    a=action('drag','拖动中',11,[],'hold');a['hidden']=True
    stage(a,'raised','start','drag');stage(a,'raised','loop','drag',repeat=12)
    a=action('put-down','放下',11,['pitch']);a['hidden']=True
    at,ms=stage(a,'fall-left','loop','drag','drop-ground',ease='fall');impulse(a,at+ms)
    _,settle=stage(a,'raised','end','drop-ground');landing(a,at+ms,settle,'drop-ground')
    a=action('happy','开心',12,['roll'])
    stage(a,'happy','single',repeat=3)
    c=clips[('happy','single')];angles=[0,5.44,10.4,10.4,5.44,0,-2.27,-7.78,-9.42,-9.42,-9.42,-2.27,0]
    for cycle in range(3):
        at=cycle*1875
        for f,v in zip(c['frames'],angles):point(a,'roll',at,v);at+=f['durationMs']
    point(a,'roll',5625,0)
    a=action('music','随音乐摆动',12,['roll'])
    stage(a,'music','start');at,ms=stage(a,'music','loop',repeat=2)
    # Reviewed B/Nomal/3: alternating trunk lean, repeated every six held frames.
    # Source timing (including 500ms holds) controls the physical beat.
    angles=[4,2,0,-2,-4,-4,4,2,0,-2,-4,-4,4,2,0,-2,-4,-4,4,2,0,-2,0,0]
    for cycle in range(2):
        t=at+cycle*4000
        for f,v in zip(clips[('music','loop')]['frames'],angles):point(a,'roll',t,v);t+=f['durationMs']
    stage(a,'music','end');point(a,'roll',at+ms+750,0)
    a=action('boundary-tour','探头 → 爬墙 → 落地',0,['roll','pitch'])
    hide(a,'left');wall(a,'left',start='left-ground')
    for a in actions:
        a['durationMs']=sum(s['durationMs'] for s in a['stages'])
        for axis in ['roll','pitch']:
            a[axis]=sorted(dict(a[axis]).items())
            if a[axis][-1][0]<a['durationMs']:a[axis].append([a['durationMs'],a[axis][-1][1] if axis=='roll' and a.get('screenBalance') else 0])
        a['events'].sort(key=lambda e:e['atMs'])
        for i,e in enumerate(a['events']):e['id']=a['id']+':'+str(i)
    result=dict(schemaVersion=1,sourceCommit=manifest['source']['commit'],anchors=anchors,
                actions=actions,all=[a['id'] for a in actions if a['group'] and not a.get('hidden')])
    canonical=json.dumps(result,ensure_ascii=False,sort_keys=True,separators=(',',':')).encode()
    result['revision']=hashlib.sha256(canonical).hexdigest()
    return result

if __name__=='__main__':
    p=PACK/'performances.json';p.write_text(json.dumps(build(),ensure_ascii=False,indent=2)+'\n')
    print('Compiled shared performance catalog:',p)
