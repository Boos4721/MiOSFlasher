/* Regression test: native-gfx packed colors must stay unsigned.
 * build72 packed RGBA with signed 32-bit bitwise ops, so any color with
 * r >= 128 (white/orange/red) became negative and the Swift replay
 * skipped those ops, gutting demo-video exports. Run: node scripts/test-native-gfx-colors.js
 */
'use strict';
const fs = require('fs');
const path = require('path');
const root = path.join(__dirname, '..');
global.window = global;
global.__nativeMeasure = (t, size) => {
  let w = 0;
  for (const ch of t) w += ch.charCodeAt(0) > 255 ? size : size * 0.55;
  return w;
};
eval(fs.readFileSync(path.join(root, 'App/Resources/Simulator/vm.js'), 'utf8'));
eval(fs.readFileSync(path.join(root, 'App/Resources/Simulator/native-gfx.js'), 'utf8'));
const blob = fs.readFileSync(path.join(root, 'themes/pure_minimal/pure_minimal.ntm'));
const info = JSON.parse(NTMNative.loadThemeBase64(blob.toString('base64')));
if (!info.ok) { console.error('theme load failed', info); process.exit(1); }
const telem = { speed: 42, power_w: 3200, bat_pct: 60, range_km: 38, gear_id: 3, ready: 1 };
const opts = { dock: 2, pop: 0, modal: null, cardAnim: 1 };
const payload = JSON.parse(NTMNative.captureBatch(
  JSON.stringify(Array(90).fill(telem)), 1 / 30,
  JSON.stringify(Array(90).fill(opts))));
// Color argument index per op code (see native-gfx.js OP table).
const colorIdx = { 3: [1], 4: [5], 5: [4], 6: [6], 7: [2, 3], 8: [2], 9: [6],
                   10: [6, 7], 11: [4], 12: [5, 6], 13: [11], 14: [5], 15: [4] };
let total = 0, negative = 0, brightRed = 0;
for (const frame of payload.frames) {
  for (const op of frame) {
    for (const i of colorIdx[op[0]] || []) {
      const v = op[i];
      if (typeof v !== 'number' || v === -1) continue;
      total++;
      if (v < 0) negative++;
      if (((v >>> 24) & 255) >= 128) brightRed++;
    }
  }
}
console.log(`native-gfx colors: total=${total} negative=${negative} r>=128=${brightRed}`);
if (total === 0 || brightRed === 0) { console.error('no bright colors captured'); process.exit(1); }
if (negative > 0) { console.error('FAIL: packed colors overflowed to negative'); process.exit(1); }
console.log('OK');
