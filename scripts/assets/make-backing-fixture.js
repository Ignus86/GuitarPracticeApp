// Generates App/UITests/Fixtures/backing.wav: a tiny backing track for the UI tests (8 kHz, 16-bit mono, 12 s):
// 1 s of silence, then a short 220 Hz pulse on every beat at 100 BPM (like demo-solo.gp).
// Usage (from the repo root): node scripts/assets/make-backing-fixture.js
const fs = require("fs");

const rate = 8000;
const seconds = 12;
const frames = rate * seconds;
const pcm = Buffer.alloc(frames * 2);
const beat = 60 / 100;
for (let i = 0; i < frames; i++) {
  const t = i / rate;
  let v = 0;
  if (t >= 1) {
    const inBeat = (t - 1) % beat;
    if (inBeat < 0.15) v = 0.5 * Math.sin(2 * Math.PI * 220 * inBeat) * Math.exp(-inBeat / 0.05);
  }
  pcm.writeInt16LE(Math.round(v * 32767), i * 2);
}

const header = Buffer.alloc(44);
header.write("RIFF", 0);
header.writeUInt32LE(36 + pcm.length, 4);
header.write("WAVE", 8);
header.write("fmt ", 12);
header.writeUInt32LE(16, 16);
header.writeUInt16LE(1, 20); // PCM
header.writeUInt16LE(1, 22); // mono
header.writeUInt32LE(rate, 24);
header.writeUInt32LE(rate * 2, 28);
header.writeUInt16LE(2, 32);
header.writeUInt16LE(16, 34);
header.write("data", 36);
header.writeUInt32LE(pcm.length, 40);
fs.writeFileSync("App/UITests/Fixtures/backing.wav", Buffer.concat([header, pcm]));
