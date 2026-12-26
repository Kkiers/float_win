'use strict';

const { contextBridge, ipcRenderer } = require('electron');

let rec = null;

function concatChunks(chunks) {
  let total = 0;
  for (const c of chunks) total += c.length;
  const out = new Float32Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.length;
  }
  return out;
}

function resample(data, srcRate, dstRate) {
  if (srcRate === dstRate) return data;
  const ratio = srcRate / dstRate;
  const newLen = Math.max(1, Math.floor(data.length / ratio));
  const out = new Float32Array(newLen);
  for (let i = 0; i < newLen; i++) {
    const pos = i * ratio;
    const i0 = Math.floor(pos);
    const i1 = Math.min(data.length - 1, i0 + 1);
    const frac = pos - i0;
    out[i] = data[i0] * (1 - frac) + data[i1] * frac;
  }
  return out;
}

function encodeWav(samples, sampleRate) {
  const numSamples = samples.length;
  const buffer = new ArrayBuffer(44 + numSamples * 2);
  const view = new DataView(buffer);
  const writeStr = (offset, str) => {
    for (let i = 0; i < str.length; i++) view.setUint8(offset + i, str.charCodeAt(i));
  };
  writeStr(0, 'RIFF');
  view.setUint32(4, 36 + numSamples * 2, true);
  writeStr(8, 'WAVE');
  writeStr(12, 'fmt ');
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, 1, true); // mono
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  writeStr(36, 'data');
  view.setUint32(40, numSamples * 2, true);
  let offset = 44;
  for (let i = 0; i < numSamples; i++) {
    let s = samples[i];
    if (s > 1) s = 1;
    else if (s < -1) s = -1;
    view.setInt16(offset, s < 0 ? s * 0x8000 : s * 0x7fff, true);
    offset += 2;
  }
  return new Uint8Array(buffer);
}

function teardown() {
  const r = rec;
  rec = null;
  if (!r) return null;
  try { r.processor.disconnect(); } catch (_) {}
  try { r.source.disconnect(); } catch (_) {}
  try {
    for (const t of r.stream.getTracks()) t.stop();
  } catch (_) {}
  try { r.ctx.close(); } catch (_) {}
  return r;
}

async function audioStart() {
  if (rec) return { recording: true };
  if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
    throw new Error('当前环境无法访问麦克风');
  }
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: {
      channelCount: 1,
      echoCancellation: true,
      noiseSuppression: true,
    },
  });
  let ctx;
  try {
    ctx = new AudioContext({ sampleRate: 16000 });
  } catch (_) {
    ctx = new AudioContext();
  }
  if (ctx.state === 'suspended') {
    try { await ctx.resume(); } catch (_) {}
  }
  const source = ctx.createMediaStreamSource(stream);
  const processor = ctx.createScriptProcessor(4096, 1, 1);
  const chunks = [];
  processor.onaudioprocess = (ev) => {
    const input = ev.inputBuffer.getChannelData(0);
    chunks.push(new Float32Array(input));
  };
  source.connect(processor);
  processor.connect(ctx.destination);
  rec = {
    stream,
    ctx,
    source,
    processor,
    chunks,
    sampleRate: ctx.sampleRate,
  };
  return { recording: true };
}

async function audioStop() {
  const r = teardown();
  if (!r) throw new Error('没有正在进行的录音');
  let samples = concatChunks(r.chunks);
  if (r.sampleRate !== 16000) samples = resample(samples, r.sampleRate, 16000);
  const wav = encodeWav(samples, 16000);
  const saved = await ipcRenderer.invoke('audio-save', wav);
  if (!saved || !saved.path) throw new Error('保存录音失败');
  return { path: saved.path };
}

const localMethods = {
  audioStart,
  audioStop,
  audioCancel: async () => {
    teardown();
    return null;
  },
  audioIsRecording: async () => ({ recording: !!rec }),
};

contextBridge.exposeInMainWorld('dfloat', {
  call: async (method, payload) => {
    if (Object.prototype.hasOwnProperty.call(localMethods, method)) {
      try {
        const data = await localMethods[method](payload);
        return JSON.stringify({ ok: true, data });
      } catch (e) {
        return JSON.stringify({ ok: false, error: (e && e.message) || String(e) });
      }
    }
    return ipcRenderer.invoke('dfloat', method, payload);
  },
});
