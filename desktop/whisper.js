'use strict';

const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

function whisperInfo(engineRoot) {
  const exe = path.join(engineRoot, 'whisper', 'whisper-cli.exe');
  const model = path.join(engineRoot, 'models', 'ggml-tiny.bin');
  return { exe, model, ready: fs.existsSync(exe) && fs.existsSync(model) };
}

/**
 * Run whisper-cli on a 16 kHz mono WAV file and return the plain text.
 * @param {{exe:string, model:string}} info
 */
function transcribe(info, file, language) {
  return new Promise((resolve, reject) => {
    if (!fs.existsSync(info.exe) || !fs.existsSync(info.model)) {
      reject(new Error('whisper 引擎或模型文件缺失'));
      return;
    }
    if (!fs.existsSync(file)) {
      reject(new Error('找不到录音文件'));
      return;
    }
    const args = [
      '-m', info.model,
      '-f', file,
      '-l', language || 'zh',
      '-nt',
      '-np',
      '-t', '4',
    ];
    const child = spawn(info.exe, args, {
      cwd: path.dirname(info.exe),
      windowsHide: true,
    });
    let stdout = '';
    let stderr = '';
    let done = false;
    const timer = setTimeout(() => {
      if (done) return;
      done = true;
      try { child.kill(); } catch (_) {}
      reject(new Error('语音转写超时'));
    }, 180000);

    child.stdout.on('data', (d) => { stdout += d.toString(); });
    child.stderr.on('data', (d) => { stderr += d.toString(); });
    child.on('error', (err) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      reject(new Error(`启动 whisper 失败：${err.message}`));
    });
    child.on('close', (code) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      if (code !== 0) {
        reject(new Error(`whisper 退出码 ${code}：${stderr.slice(-400)}`));
        return;
      }
      resolve(cleanOutput(stdout, stderr));
    });
  });
}

function cleanOutput(stdout, stderr) {
  let text = (stdout || '').trim();
  if (!text) {
    // Some versions print the result to stderr.
    text = (stderr || '').trim();
  }
  // Drop timestamp prefixes if -nt was not honored.
  text = text.replace(/^\[[^\]]*-->\s*[^\]]*\]\s*/gm, '');
  // Drop whisper.cpp log lines.
  text = text
    .split(/\r?\n/)
    .filter((l) => {
      const t = l.trim();
      if (!t) return false;
      if (/^(whisper_|ggml_|system_info|main:|output_|auto-detected|processing|load_backend|using|failed|error)/i.test(t)) return false;
      return true;
    })
    .join('\n');
  return text.trim();
}

module.exports = { whisperInfo, transcribe };
