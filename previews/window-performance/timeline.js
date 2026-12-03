/** Sample both the original picture and window angle from one source-frame clock. */
export function createHeadSynchronizedTimeline(clip, { headPoseAngles, headAngleScale = 1, loopCount = 3 }) {
  if (!clip?.frames?.length || headPoseAngles?.length !== clip.frames.length) {
    throw new Error('头部姿势标注必须与原动画逐帧对应。');
  }
  if (!Number.isFinite(headAngleScale) || headAngleScale < 0 || !Number.isInteger(loopCount) || loopCount < 1) {
    throw new Error('动作幅度或循环次数无效。');
  }
  let cycleMs = 0;
  const frames = clip.frames.map((frame, index) => {
    if (!Number.isFinite(frame.durationMs) || frame.durationMs <= 0 || !Number.isFinite(headPoseAngles[index])) {
      throw new Error('原动画的帧时长或头部姿势标注无效。');
    }
    const entry = { frame, index, startMs: cycleMs, endMs: cycleMs + frame.durationMs, headAngle: headPoseAngles[index] };
    cycleMs = entry.endMs;
    return entry;
  });
  const rightPeak = Math.max(...headPoseAngles, 0);
  const leftPeak = Math.abs(Math.min(...headPoseAngles, 0));
  const durationMs = cycleMs * loopCount;
  const positive = frames.find((entry) => entry.headAngle === rightPeak);
  const negative = frames.find((entry) => entry.headAngle === -leftPeak);
  const recovered = frames.find((entry) => entry.index > (negative?.index ?? 0) && entry.headAngle === 0);

  return {
    cycleMs, durationMs, loopCount,
    markers: [
      { at: 0, label: '开头' },
      ...(rightPeak ? [{ at: positive.startMs, label: '向右歪' }] : []),
      ...(leftPeak ? [{ at: negative.startMs, label: '向左歪' }] : []),
      ...(recovered ? [{ at: recovered.startMs, label: '回到中间' }] : []),
    ],
    sample(progressMs) {
      const progress = Number.isFinite(progressMs) ? Math.min(durationMs, Math.max(0, progressMs)) : 0;
      const finished = progress >= durationMs;
      const cycleIndex = finished ? loopCount - 1 : Math.floor(progress / cycleMs);
      const cycleTimeMs = finished ? cycleMs : progress - cycleIndex * cycleMs;
      const entry = finished ? frames.at(-1) : frames.find((item) => cycleTimeMs < item.endMs);
      const roll = entry.headAngle * headAngleScale;
      return {
        frame: entry.frame,
        frameIndex: entry.index,
        frameStartMs: entry.startMs,
        frameEndMs: entry.endMs,
        cycleIndex, cycleTimeMs, finished,
        headAngleDegrees: entry.headAngle,
        rollDegrees: roll,
        phase: roll > 0 ? '向右歪' : roll < 0 ? '向左歪' : '中位',
      };
    },
  };
}

/** One playback-rate multiplier advances the shared picture-and-window progress. */
export function advanceProgress(progressMs, elapsedMs, playbackRate, durationMs) {
  if (![progressMs, elapsedMs, playbackRate, durationMs].every(Number.isFinite) || elapsedMs < 0 || playbackRate < 0) {
    throw new Error('播放进度参数无效。');
  }
  return Math.min(durationMs, Math.max(0, progressMs + elapsedMs * playbackRate));
}
