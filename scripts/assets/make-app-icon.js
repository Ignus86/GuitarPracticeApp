// Generates App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png (1024x1024 RGB, no alpha:
// App Store icons must be opaque). Pure Node (zlib), no dependencies. Run: node scripts/assets/make-app-icon.js
const fs = require('fs');
const zlib = require('zlib');
const path = require('path');

const N = 1024;
const px = Buffer.alloc(N * N * 3);
const set = (x, y, [r, g, b], a = 1) => {
  if (x < 0 || y < 0 || x >= N || y >= N) return;
  const i = (y * N + x) * 3;
  px[i] = Math.round(px[i] * (1 - a) + r * a);
  px[i + 1] = Math.round(px[i + 1] * (1 - a) + g * a);
  px[i + 2] = Math.round(px[i + 2] * (1 - a) + b * a);
};
// Background: dark blue to violet diagonal gradient.
for (let y = 0; y < N; y++) for (let x = 0; x < N; x++) {
  const t = (x + y) / (2 * N);
  set(x, y, [Math.round(18 + 40 * t), Math.round(22 + 8 * t), Math.round(48 + 60 * t)]);
}
// Six strings.
const top = 260, gap = 100;
for (let s = 0; s < 6; s++) {
  const y0 = top + s * gap, w = 3 + s;            // low strings thicker
  for (let y = y0 - w; y <= y0 + w; y++) for (let x = 0; x < N; x++) set(x, y, [210, 214, 230], 0.75);
}
// "Now" line.
for (let x = 300; x < 316; x++) for (let y = 190; y < 834; y++) set(x, y, [255, 159, 64]);
// Notes: anti-aliased discs.
const disc = (cx, cy, r, color) => {
  for (let y = cy - r - 2; y <= cy + r + 2; y++) for (let x = cx - r - 2; x <= cx + r + 2; x++) {
    const d = Math.hypot(x - cx, y - cy);
    const a = Math.max(0, Math.min(1, r + 0.5 - d));
    if (a > 0) set(x, y, color, a);
  }
};
disc(308, top + 2 * gap, 44, [52, 199, 89]);         // hit, on the now line (green)
disc(520, top + 1 * gap, 40, [255, 204, 0]);         // early/late (yellow)
disc(700, top + 3 * gap, 40, [245, 245, 250]);       // upcoming (white)
disc(880, top + 0 * gap, 40, [245, 245, 250]);
disc(150, top + 4 * gap, 40, [52, 199, 89]);

// PNG encoding.
const raw = Buffer.alloc((N * 3 + 1) * N);
for (let y = 0; y < N; y++) { raw[y * (N * 3 + 1)] = 0; px.copy(raw, y * (N * 3 + 1) + 1, y * N * 3, (y + 1) * N * 3); }
const crcTable = Array.from({ length: 256 }, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc = (buf) => { let c = 0xffffffff; for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const chunk = (type, data) => {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type), data]);
  const c = Buffer.alloc(4); c.writeUInt32BE(crc(td));
  return Buffer.concat([len, td, c]);
};
const ihdr = Buffer.alloc(13);
ihdr.writeUInt32BE(N, 0); ihdr.writeUInt32BE(N, 4); ihdr[8] = 8; ihdr[9] = 2; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
const png = Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr),
  chunk('IDAT', zlib.deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0))]);
const out = path.join(__dirname, '../../App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png');
fs.writeFileSync(out, png);
console.log('wrote', out, png.length, 'bytes');
