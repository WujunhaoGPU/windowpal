// Same source frames, milliseconds and anchors as SpriteKit. This browser view
// previews original animation; the physical phone remains the renderer of record.
export function frameAt(action,manifest,ms) {
  ms=Math.max(0,Math.min(action.durationMs,ms));
  const stage=action.stages.findLast(s=>ms>=s.atMs)??action.stages[0];
  const clip=manifest.clips.find(c=>c.id===stage.asset&&c.phase===stage.phase);
  const duration=clip.frames.reduce((n,f)=>n+f.durationMs,0);
  let remainder=Math.min(stage.durationMs-.0001,Math.max(0,ms-stage.atMs))%duration;
  let frame=clip.frames.at(-1);
  for(const f of clip.frames){if(remainder<f.durationMs){frame=f;break;}remainder-=f.durationMs;}
  return {frame,stage};
}
export function layoutAt(action,catalog,manifest,ms,width=852,height=393) {
  const {frame,stage}=frameAt(action,manifest,ms);
  const scale=Math.min(height*.82,width*.90)/1000;
  const anchor=name=>{
    const a=catalog.anchors[name];
    return [a[0]*width-(a[2]-500)*scale,a[1]*height-(970-a[3])*scale];
  };
  let u=Math.max(0,Math.min(1,(ms-stage.atMs)/stage.durationMs));
  if(stage.easing==='smooth')u=u*u*(3-2*u);if(stage.easing==='fall')u*=u;
  const a=anchor(stage.start),b=anchor(stage.end);
  const baseline=stage.floorBaseline?stage.floorBaseline[0]+(stage.floorBaseline[1]-stage.floorBaseline[0])*u:970;
  const x=a[0]+(b[0]-a[0])*u,y=a[1]+(b[1]-a[1])*u+(baseline-970)*scale;
  return {frame,stage,left:x+(-frame.sourceSize[0]/2+frame.trimOffset[0])*scale,
    top:height-y-(970-frame.trimOffset[1])*scale,width:frame.sourceSize[0]*scale,height:frame.sourceSize[1]*scale};
}
