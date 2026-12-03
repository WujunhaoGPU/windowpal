import { createHeadSynchronizedTimeline, advanceProgress } from './timeline.js';

const $ = (selector) => document.querySelector(selector);
const stage = $('#window-stage');
const pet = $('#pet');
const playButton = $('#play');
const replayButton = $('#replay');
const timeline = $('#timeline');
const timeOutput = $('#time');
const phaseStatus = $('#phase-status');
const phasePicker = $('#phase-picker');
const shell = $('#preview-shell');
const theater = $('#theater');
const scaleLayer = $('#stage-scale');
const query = new URLSearchParams(location.search);

const DEFAULT_CALIBRATION = {
  stage: { width: 852, height: 393 },
  happy: { canvasHeightRatio: .82, centerX: .5, footAnchor: [500, 970], headAngleScale: 1, loopCount: 3 },
  'rope-skipping': { canvasHeightRatio: .82, centerX: .5, footAnchor: [500, 970], pitchDegrees: 3, landingPulseMs: 300, loopCount: 3 },
  frameOverrides: {},
};

let calibration = DEFAULT_CALIBRATION;
let cues = {};
let clips = [];
let scenes = {};
let selected = query.get('scene') === 'rope' ? 'rope' : 'happy';
let playing = false;
let playbackRate = 1;
let timeMs = 0;
let previousTick = null;
let ready = false;
let lastTexture = '';
let lastPhase = '';
let animationFrame = null;
const loadedImages = new Map();

const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
const ease = (value) => value * value * (3 - 2 * value);
const duration = (frames = []) => frames.reduce((sum, frame) => sum + frame.durationMs, 0);

async function readJSON(path) {
  const response = await fetch(path, { cache: 'no-store' });
  if (!response.ok) throw new Error(`无法打开 ${path}`);
  return response.json();
}

function loadImage(path) {
  if (loadedImages.has(path)) return loadedImages.get(path);
  const result = new Promise((resolve, reject) => {
    const image = new Image();
    image.decoding = 'async';
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error('有一张动作图片暂时无法打开，请刷新后重试。'));
    image.src = path;
  });
  loadedImages.set(path, result);
  return result;
}

function clipFor(id, phase) { return clips.find((clip) => clip.id === id && clip.phase === phase); }

function buildScenes() {
  const happy = clipFor('happy', 'single');
  const ropeStart = clipFor('rope-skipping', 'start');
  const ropeLoop = clipFor('rope-skipping', 'loop');
  const ropeEnd = clipFor('rope-skipping', 'end');
  if (!happy?.frames?.length || !ropeLoop?.frames?.length) {
    throw new Error('动作还没有准备完整，请稍后刷新。');
  }
  for (const clip of clips) {
    for (const frame of clip.frames) {
      if (!Number.isFinite(frame.durationMs) || frame.durationMs <= 0) throw new Error('动作时长无效。');
      if (!Array.isArray(frame.sourceSize) || frame.sourceSize.length !== 2) throw new Error('动作画布信息不完整。');
    }
  }
  const happyTimeline = createHeadSynchronizedTimeline(happy, calibration.happy);
  scenes.happy = {
    id: 'happy', assetID: 'happy', durationMs: happyTimeline.durationMs, happyTimeline,
    description: '窗口跟着头部，同方向、同节奏地左右摇摆。',
    summary: `${happyTimeline.cycleMs / 1000} 秒一轮 · 与头部同幅同频`,
    sample: (ms) => happyTimeline.sample(ms),
    phases: happyTimeline.markers,
  };
  const sequence = [];
  let cursor = 0;
  const append = (clip, cycle) => {
    if (!clip) return;
    clip.frames.forEach((frame, index) => {
      sequence.push({ start: cursor, end: cursor + frame.durationMs, frame, phase: clip.phase, cycle, index });
      cursor += frame.durationMs;
    });
  };
  append(ropeStart, -1);
  const startDuration = cursor;
  const loopDuration = duration(ropeLoop.frames);
  const loopCount = Math.max(1, Math.floor(calibration['rope-skipping'].loopCount));
  for (let cycle = 0; cycle < loopCount; cycle += 1) append(ropeLoop, cycle);
  const endStart = cursor;
  append(ropeEnd, loopCount);
  const loopCues = cues['rope-skipping']?.loop ?? [];
  const landings = [];
  for (let cycle = 0; cycle < loopCount; cycle += 1) {
    for (const cue of loopCues) {
      if (cue.type === 'landing' && Number.isFinite(cue.timeMs)) {
        if (cue.repeatOnly && cycle === 0) continue;
        landings.push(startDuration + cycle * loopDuration + cue.timeMs);
      }
    }
  }
  for (const cue of cues['rope-skipping']?.end ?? []) {
    if (cue.type === 'landing' && Number.isFinite(cue.timeMs)) landings.push(endStart + cue.timeMs);
  }
  landings.sort((a, b) => a - b);
  scenes.rope = {
    id: 'rope', assetID: 'rope-skipping', durationMs: cursor, sequence, startDuration, loopDuration, loopCount, landings,
    description: '每次落地，窗口轻轻低一下头，再回到原位。',
    summary: `落地轻点 ${calibration['rope-skipping'].pitchDegrees}°`,
    frameAt: (ms) => (sequence.find((entry) => ms < entry.end) ?? sequence.at(-1)).frame,
    phases: [
      { at: 0, label: '准备' },
      { at: startDuration, label: '开始跳绳' },
      ...(landings.length ? [{ at: landings[0], label: '第一次落地', previewAt: landings[0] + calibration['rope-skipping'].landingPulseMs * .23 }] : []),
      { at: endStart, label: '绊绳，站稳' },
    ].sort((a, b) => a.at - b.at),
  };
}

function currentPhase() {
  const phases = scenes[selected].phases;
  return [...phases].reverse().find((phase) => timeMs >= phase.at) ?? phases[0];
}

function currentPhaseLabel() {
  if (selected === 'happy') return scenes.happy.sample(timeMs).phase;
  const scene = scenes.rope;
  const entry = scene.sequence.find((item) => timeMs < item.end) ?? scene.sequence.at(-1);
  if (entry.phase === 'start') return '准备';
  if (entry.phase === 'end') return '绊绳，站稳';
  const landing = scene.landings.some((ms) => timeMs >= ms && timeMs < ms + calibration['rope-skipping'].landingPulseMs);
  return landing ? '落地' : '跳绳';
}

function happyRoll(ms) {
  return scenes.happy.sample(ms).rollDegrees;
}

function ropePitch(ms) {
  const config = calibration['rope-skipping'];
  const pulseMs = config.landingPulseMs;
  let pitch = 0;
  for (const landing of scenes.rope.landings) {
    // Each pulse starts at the actual landing frame, peaks quickly, then settles.
    const progress = (ms - landing) / pulseMs;
    if (progress < 0 || progress > 1) continue;
    const weight = progress < .23 ? ease(progress / .23) : 1 - ease((progress - .23) / .77);
    pitch = Math.max(pitch, config.pitchDegrees * weight);
  }
  return pitch;
}

function positionPet(frame) {
  const config = calibration[scenes[selected].assetID];
  const override = calibration.frameOverrides?.[frame.texture] ?? {};
  const sourceSize = frame.sourceSize;
  const anchor = override.footAnchor ?? config.footAnchor;
  const trim = frame.trimOffset ?? [0, 0];
  const scale = calibration.stage.height * (override.canvasHeightRatio ?? config.canvasHeightRatio) / sourceSize[1];
  // Keep original canvas coordinates. sourceBBox is calibration metadata only;
  // alpha bounds are never re-centered between frames, which would erase the jump.
  const naturalWidth = pet.naturalWidth || sourceSize[0];
  const naturalHeight = pet.naturalHeight || sourceSize[1];
  pet.style.width = `${naturalWidth * scale}px`;
  pet.style.height = `${naturalHeight * scale}px`;
  const x = calibration.stage.width * config.centerX - anchor[0] * scale + trim[0] * scale;
  const y = calibration.stage.height - anchor[1] * scale + trim[1] * scale;
  pet.style.transform = `translate3d(${x}px, ${y}px, 0)`;
}

function render() {
  if (!ready) return;
  const scene = scenes[selected];
  const sharedSample = scene.sample?.(timeMs);
  const frame = sharedSample?.frame ?? scene.frameAt(Math.min(timeMs, Math.max(0, scene.durationMs - .001)));
  const texture = `assets/${frame.texture}`;
  if (texture !== lastTexture) {
    lastTexture = texture;
    pet.src = texture;
  }
  positionPet(frame);
  const roll = sharedSample?.rollDegrees ?? 0;
  const pitch = selected === 'rope' ? ropePitch(timeMs) : 0;
  stage.style.transform = `rotateZ(${roll.toFixed(4)}deg) rotateX(${pitch.toFixed(4)}deg)`;
  timeline.value = (timeMs / 1000).toFixed(3);
  timeline.setAttribute('aria-valuetext', `${(timeMs / 1000).toFixed(1)} 秒`);
  timeOutput.value = `${(timeMs / 1000).toFixed(1)} / ${(scene.durationMs / 1000).toFixed(1)} 秒`;
  const phaseLabel = currentPhaseLabel();
  if (phaseLabel !== lastPhase) {
    lastPhase = phaseLabel;
    phaseStatus.textContent = phaseLabel;
  }
  phasePicker.querySelectorAll('button').forEach((button) => {
    if (Math.abs(Number(button.dataset.previewTime) - timeMs) < 180) button.setAttribute('aria-current', 'step');
    else button.removeAttribute('aria-current');
  });
  if (!playing && timeMs === scene.durationMs) phaseStatus.textContent = '播放结束';
}

function resize() {
  const { width, height } = calibration.stage;
  scaleLayer.style.width = `${width}px`;
  scaleLayer.style.height = `${height}px`;
  const maxHeadAngle = Math.max(0, ...(calibration.happy.headPoseAngles ?? [0]).map(Math.abs));
  const radians = Math.min(89, maxHeadAngle * calibration.happy.headAngleScale) * Math.PI / 180;
  const boundingWidth = width * Math.cos(radians) + height * Math.sin(radians);
  const boundingHeight = width * Math.sin(radians) + height * Math.cos(radians);
  const scale = Math.min((theater.clientWidth - 24) / boundingWidth, (theater.clientHeight - 24) / boundingHeight);
  scaleLayer.style.transform = `translate(-50%, -50%) scale(${Math.max(.1, scale)})`;
}

function setPlaying(value) {
  if (!ready) return;
  playing = value;
  previousTick = null;
  playButton.textContent = playing ? '暂停' : '播放';
  if (playing && timeMs >= scenes[selected].durationMs) timeMs = 0;
  if (playing && !animationFrame) animationFrame = requestAnimationFrame(tick);
  if (!playing && animationFrame) {
    cancelAnimationFrame(animationFrame);
    animationFrame = null;
  }
  render();
}

function tick(now) {
  animationFrame = null;
  if (!playing) return;
  if (previousTick !== null) timeMs = advanceProgress(timeMs, Math.min(100, Math.max(0, now - previousTick)), playbackRate, scenes[selected].durationMs);
  previousTick = now;
  if (timeMs >= scenes[selected].durationMs) {
    timeMs = scenes[selected].durationMs;
    setPlaying(false);
    return;
  }
  render();
  animationFrame = requestAnimationFrame(tick);
}

function seek(seconds) {
  if (!ready) return;
  timeMs = clamp(Number(seconds) * 1000 || 0, 0, scenes[selected].durationMs);
  previousTick = null;
  lastPhase = '';
  render();
}

function setPlaybackRate(value) {
  if (!Number.isFinite(Number(value)) || Number(value) <= 0) return;
  playbackRate = clamp(Number(value), .25, 2);
  previousTick = null;
}

function selectScene(name) {
  if (!ready || !scenes[name]) return;
  setPlaying(false);
  selected = name;
  timeMs = 0;
  lastPhase = '';
  const scene = scenes[name];
  document.querySelectorAll('[data-scene]').forEach((button) => {
    const active = button.dataset.scene === name;
    button.setAttribute('aria-selected', String(active));
    button.tabIndex = active ? 0 : -1;
  });
  $('#preview-panel').setAttribute('aria-labelledby', `tab-${name}`);
  $('#scene-description').textContent = scene.description;
  $('#motion-summary').textContent = scene.summary;
  timeline.max = String(scene.durationMs / 1000);
  phasePicker.replaceChildren(...scene.phases.map((phase) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = phase.label;
    button.dataset.time = String(phase.at);
    button.dataset.previewTime = String(phase.previewAt ?? phase.at);
    button.addEventListener('click', () => { setPlaying(false); seek((phase.previewAt ?? phase.at) / 1000); });
    return button;
  }));
  render();
}

playButton.addEventListener('click', () => setPlaying(!playing));
replayButton.addEventListener('click', () => { seek(0); setPlaying(true); });
timeline.addEventListener('input', () => { setPlaying(false); seek(timeline.value); });
document.querySelectorAll('[data-scene]').forEach((button) => {
  button.addEventListener('click', () => selectScene(button.dataset.scene));
  button.addEventListener('keydown', (event) => {
    if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) return;
    event.preventDefault();
    const name = event.key === 'Home' ? 'happy' : event.key === 'End' ? 'rope' : selected === 'happy' ? 'rope' : 'happy';
    selectScene(name);
    $(`#tab-${name}`).focus();
  });
});
document.addEventListener('keydown', (event) => {
  if (event.code === 'Space' && !['BUTTON', 'INPUT', 'A'].includes(document.activeElement.tagName)) {
    event.preventDefault();
    setPlaying(!playing);
  }
});
document.addEventListener('visibilitychange', () => { if (document.hidden) setPlaying(false); });
$('#outline').addEventListener('change', (event) => stage.classList.toggle('with-outline', event.target.checked));
$('#fullscreen').addEventListener('click', async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else if (shell.requestFullscreen) await shell.requestFullscreen();
  } catch {
    phaseStatus.textContent = '浏览器暂不支持全屏，可以放大窗口观看。';
  }
});
document.addEventListener('fullscreenchange', () => {
  $('#fullscreen').textContent = document.fullscreenElement ? '退出全屏' : '全屏观看';
  resize();
});
new ResizeObserver(resize).observe(theater);

async function initialize() {
  try {
    const [manifest, customCalibration, eventCues] = await Promise.all([
      readJSON('assets/manifest.json'),
      readJSON('calibration.json'),
      readJSON('assets/cues.json'),
    ]);
    calibration = { ...DEFAULT_CALIBRATION, ...customCalibration };
    cues = eventCues;
    clips = manifest.clips;
    buildScenes();
    const textures = [...new Set(clips.flatMap((clip) => clip.frames.map((frame) => `assets/${frame.texture}`)))];
    await Promise.all(textures.map(loadImage));
    ready = true;
    pet.hidden = false;
    playButton.disabled = false;
    replayButton.disabled = false;
    timeline.disabled = false;
    selectScene(selected);
    if (query.has('rate')) setPlaybackRate(query.get('rate'));
    resize();
    if (query.has('t')) seek(query.get('t'));
    // Playback starts only by an explicit control or a requested autoplay URL.
    if (query.get('autoplay') === '1' && !matchMedia('(prefers-reduced-motion: reduce)').matches) setPlaying(true);
    return true;
  } catch (error) {
    $('#asset-error').hidden = false;
    $('#asset-error').textContent = error.message;
    phaseStatus.textContent = '动作暂时无法打开';
    return false;
  }
}

const readiness = initialize();
window.performancePreview = {
  readiness,
  select: selectScene,
  seek,
  setPlaybackRate,
  play: () => setPlaying(true),
  pause: () => setPlaying(false),
  replay: () => { seek(0); setPlaying(true); },
  getState: () => ({
    ready, scene: selected, playing, playbackRate, timeSeconds: timeMs / 1000,
    durationSeconds: ready ? scenes[selected].durationMs / 1000 : null,
    phase: ready ? currentPhaseLabel() : null,
    rollDegrees: ready && selected === 'happy' ? happyRoll(timeMs) : 0,
    sourceFrame: ready && selected === 'happy' ? scenes.happy.sample(timeMs).frameIndex : null,
    sourceCycleMs: ready && selected === 'happy' ? scenes.happy.happyTimeline.cycleMs : null,
    pitchDegrees: ready && selected === 'rope' ? ropePitch(timeMs) : 0,
    landingTimesSeconds: ready && selected === 'rope' ? scenes.rope.landings.map((ms) => ms / 1000) : [],
  }),
};
