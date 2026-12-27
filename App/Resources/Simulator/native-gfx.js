/* Native (JavaScriptCore) Gfx for demo-video export.
 *
 * Runs the same vm.js bytecode VM in-process instead of WKWebView, so frame
 * rendering can continue in the background (WKWebView JS is suspended when
 * the app backgrounds / the screen locks). Drawing calls are recorded as
 * compact ops and replayed by Swift CoreGraphics with CanvasGfx semantics.
 * Dynamic-text measurement is the one synchronous native callback, because
 * the VM uses the measured width for layout during the frame.
 *
 * Host must provide: __nativeMeasure(text, size) -> width (points).
 * Optional: __nativeGfxHashMode = true records a RecordingGfx-compatible
 * sequence hash for equivalence tests.
 */
'use strict';

(function () {
  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function bytesToBase64(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var a = bytes[i];
      var b = i + 1 < bytes.length ? bytes[i + 1] : 0;
      var c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out += B64[a >> 2] + B64[((a & 3) << 4) | (b >> 4)];
      out += i + 1 < bytes.length ? B64[((b & 15) << 2) | (c >> 6)] : '=';
      out += i + 2 < bytes.length ? B64[c & 63] : '=';
    }
    return out;
  }
  function base64ToBytes(b64) {
    var bin = atob(b64);
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i) & 255;
    return out;
  }

  // Op codes (kept in sync with NativeTourRenderer.swift).
  var OP = {
    beginFrame: 1, endFrame: 2, clear: 3, fillRect: 4, pasteMask: 5,
    pasteMaskScaled: 6, poly: 7, polyline: 8, arc: 9, rrect: 10,
    radialGlow: 11, linearGrad: 12, spriteRot: 13, dynText: 14,
    naviIcon: 15, hostBodyText: 16, clipPush: 17, clipPop: 18
  };

  function NativeGfx() {
    this.frames = [];          // completed frames in current batch: [ops,...]
    this.ops = null;           // current frame ops
    this.pendingMasks = [];    // masks first seen in current batch
    this.seenMasks = new Set();
    this.measureCache = new Map();
    this.discard = false;      // fast-forward: evolve VM state, record nothing
    this.hashMode = !!globalThis.__nativeGfxHashMode;
    this.counts = {};
    this.seqHash = 2166136261;
    this.frameCount = 0;
    this.maskKinds = {};
  }
  NativeGfx.prototype._rec = function (name, sig) {
    if (!this.hashMode) return;
    this.counts[name] = (this.counts[name] || 0) + 1;
    var h = this.seqHash;
    var s = name + ':' + sig;
    for (var i = 0; i < s.length; i++) {
      h ^= s.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    this.seqHash = h >>> 0;
  };
  NativeGfx.prototype._c = function (col) { return col ? col.join(',') : '-'; };
  function r2(v) { return Math.round(Number(v) * 100) / 100; }
  function packCol(col) {
    if (!col) return -1;
    // >>> 0: keep the packed RGBA unsigned. Without it, any color with
    // r >= 128 overflows JS's signed 32-bit bitwise ops to a negative
    // number, which the Swift replay treats as "no color" and skips the
    // op entirely (build72 demo exports lost most white/orange elements).
    return (((Math.round(col[0]) & 255) << 24) | ((Math.round(col[1]) & 255) << 16) |
           ((Math.round(col[2]) & 255) << 8) | (Math.round(col[3]) & 255)) >>> 0;
  }
  function flatPts(pts) {
    var out = new Array(pts.length * 2);
    for (var i = 0; i < pts.length; i++) { out[i * 2] = r2(pts[i][0]); out[i * 2 + 1] = r2(pts[i][1]); }
    return out;
  }
  NativeGfx.prototype._push = function (op) {
    if (!this.discard && this.ops) this.ops.push(op);
  };
  NativeGfx.prototype._mask = function (mask) {
    if (this.discard || !mask) return;
    if (!this.seenMasks.has(mask.id)) {
      this.seenMasks.add(mask.id);
      this.pendingMasks.push({
        id: mask.id, w: mask.w, h: mask.h, data: bytesToBase64(mask.data)
      });
    }
  };
  NativeGfx.prototype.beginFrame = function () {
    this.frameCount++;
    this.ops = [];
    this._push([OP.beginFrame]);
  };
  NativeGfx.prototype.endFrame = function () {
    this._push([OP.endFrame]);
    if (!this.discard && this.ops) this.frames.push(this.ops);
    this.ops = null;
  };
  NativeGfx.prototype.clear = function (col) {
    this._rec('clear', this._c(col));
    this._push([OP.clear, packCol(col)]);
  };
  NativeGfx.prototype.fillRect = function (x, y, w, h, col) {
    this._rec('fillRect', [x, y, w, h, this._c(col)].join('|'));
    this._push([OP.fillRect, r2(x), r2(y), r2(w), r2(h), packCol(col)]);
  };
  NativeGfx.prototype.pasteMask = function (mask, dx, dy, col, scan) {
    this.maskKinds[mask.kind] = (this.maskKinds[mask.kind] || 0) + 1;
    this._rec('pasteMask', [mask.id, dx, dy, this._c(col), scan ? 1 : 0].join('|'));
    this._mask(mask);
    this._push([OP.pasteMask, mask.id, r2(dx), r2(dy), packCol(col), scan ? 1 : 0]);
  };
  NativeGfx.prototype.pasteMaskScaled = function (mask, dx, dy, dw, dh, col, scan) {
    this.maskKinds[mask.kind] = (this.maskKinds[mask.kind] || 0) + 1;
    this._rec('pasteMaskScaled', [mask.id, dx, dy, dw, dh, this._c(col), scan ? 1 : 0].join('|'));
    this._mask(mask);
    this._push([OP.pasteMaskScaled, mask.id, r2(dx), r2(dy), r2(dw), r2(dh), packCol(col), scan ? 1 : 0]);
  };
  NativeGfx.prototype.poly = function (pts, fill, stroke, lw, tag) {
    this._rec('poly', pts.length + '|' + this._c(fill) + '|' + this._c(stroke));
    if (tag) this.counts['poly:' + tag] = (this.counts['poly:' + tag] || 0) + 1;
    this._push([OP.poly, flatPts(pts), packCol(fill), packCol(stroke), r2(lw)]);
  };
  NativeGfx.prototype.polyline = function (pts, col, lw, closed, tag) {
    this._rec('polyline', pts.length + '|' + this._c(col));
    if (tag) this.counts['polyline:' + tag] = (this.counts['polyline:' + tag] || 0) + 1;
    this._push([OP.polyline, flatPts(pts), packCol(col), r2(lw), closed ? 1 : 0]);
  };
  NativeGfx.prototype.arc = function (cx, cy, r, a0, a1, col, lw, mode) {
    this._rec('arc', [Math.round(cx), Math.round(cy), Math.round(r), mode].join('|'));
    this._push([OP.arc, r2(cx), r2(cy), r2(r), r2(a0), r2(a1), packCol(col), r2(lw), mode]);
  };
  NativeGfx.prototype.rrect = function (x, y, w, h, rad, fill, stroke, lw) {
    this._rec('rrect', [Math.round(x), Math.round(y), Math.round(w), Math.round(h)].join('|'));
    this._push([OP.rrect, r2(x), r2(y), r2(w), r2(h), r2(rad), packCol(fill), packCol(stroke), r2(lw)]);
  };
  NativeGfx.prototype.radialGlow = function (cx, cy, r, col) {
    this._rec('radialGlow', [Math.round(cx), Math.round(cy), Math.round(r)].join('|'));
    this._push([OP.radialGlow, r2(cx), r2(cy), r2(r), packCol(col)]);
  };
  NativeGfx.prototype.linearGrad = function (x, y, w, h, c0, c1, v) {
    this._rec('linearGrad', [Math.round(x), Math.round(y), Math.round(w), Math.round(h), v ? 1 : 0].join('|'));
    this._push([OP.linearGrad, r2(x), r2(y), r2(w), r2(h), packCol(c0), packCol(c1), v ? 1 : 0]);
  };
  NativeGfx.prototype.spriteRot = function (mask, cx, cy, ang, sx, sy, px, py, col) {
    this.maskKinds[mask.kind] = (this.maskKinds[mask.kind] || 0) + 1;
    this._rec('spriteRot', [mask.id, Math.round(cx), Math.round(cy)].join('|'));
    this._mask(mask);
    this._push([OP.spriteRot, mask.id, mask.w, mask.h, r2(cx), r2(cy), ang, sx, sy, r2(px), r2(py), packCol(col)]);
  };
  NativeGfx.prototype.measureDynText = function (text, size) {
    var key = size + '|' + text;
    var w = this.measureCache.get(key);
    if (w === undefined) {
      w = Number(globalThis.__nativeMeasure(String(text), Number(size))) || 0;
      if (this.measureCache.size > 512) this.measureCache.clear();
      this.measureCache.set(key, w);
    }
    return w;
  };
  NativeGfx.prototype.dynText = function (text, x, y, size, col, align, maxW) {
    this._rec('dynText', text);
    // CanvasGfx truncation, using the same native measurement.
    var s = String(text);
    if (maxW > 12 && this.measureDynText(s, size) > maxW) {
      var lo = 0, hi = s.length;
      while (lo < hi) {
        var mid = (lo + hi + 1) >> 1;
        if (this.measureDynText(s.slice(0, mid) + '...', size) <= maxW) lo = mid;
        else hi = mid - 1;
      }
      s = lo > 0 ? s.slice(0, lo) + '...' : '...';
    }
    this._push([OP.dynText, s, r2(x), r2(y), size, packCol(col), align]);
  };
  NativeGfx.prototype.naviIcon = function (cx, cy, size, col, icon) {
    this._rec('naviIcon', icon);
    this._push([OP.naviIcon, r2(cx), r2(cy), r2(size), packCol(col), icon]);
  };
  NativeGfx.prototype.hostBodyText = function (text) {
    this._rec('hostBodyText', text);
    this._push([OP.hostBodyText, String(text)]);
  };
  NativeGfx.prototype.clipPush = function (x, y, w, h) {
    this._rec('clipPush', [x, y, w, h].join('|'));
    this._push([OP.clipPush, r2(x), r2(y), r2(w), r2(h)]);
  };
  NativeGfx.prototype.clipPop = function () {
    this._rec('clipPop', '');
    this._push([OP.clipPop]);
  };
  NativeGfx.prototype.takeBatch = function () {
    var payload = { masks: this.pendingMasks, frames: this.frames };
    this.pendingMasks = [];
    this.frames = [];
    return JSON.stringify(payload);
  };

  var pkg = null;
  var vm = null;
  var gfx = null;

  function themeInfoJSON(blob) {
    var dock = (typeof NTMVM.probeDockLayout === 'function')
      ? NTMVM.probeDockLayout(pkg) : { programs: [], labels: {} };
    return JSON.stringify({
      ok: true,
      title: pkg.title || '',
      slug: pkg.slug || '',
      size: blob.length,
      flags: pkg.flags || 0,
      programs: Array.from(pkg.progs.keys()).sort(function (a, b) { return a - b; }),
      dock: dock.programs.map(function (p) {
        return { program: p, label: dock.labels[p] || '' };
      })
    });
  }

  globalThis.NTMNative = {
    loadThemeBase64: function (b64) {
      try {
        if (typeof b64 !== 'string' || !b64.length) throw new Error('空主题数据');
        var blob = base64ToBytes(b64);
        pkg = new NTMVM.NtmPackage(blob);
        gfx = new NativeGfx();
        vm = new NTMVM.NtmVM(pkg, gfx);
        return themeInfoJSON(blob);
      } catch (e) {
        pkg = null; vm = null; gfx = null;
        return JSON.stringify({ ok: false, error: String((e && e.message) || e) });
      }
    },
    resetCapture: function () {
      if (!pkg) return 'no-package';
      gfx = new NativeGfx();
      vm = new NTMVM.NtmVM(pkg, gfx);
      return 'ok';
    },
    // Render a batch and return recorded ops. telems/opts are JSON arrays.
    captureBatch: function (telemArrayJSON, dt, optsArrayJSON) {
      if (!pkg || !vm) return '';
      var telems = JSON.parse(telemArrayJSON);
      var optsArray = JSON.parse(optsArrayJSON);
      var step = (typeof dt === 'number' && dt > 0) ? Math.min(0.1, dt) : (1 / 30);
      var defaultOpts = { dock: 2, pop: 0, modal: null, cardAnim: 1, standby: false };
      gfx.discard = false;
      for (var f = 0; f < telems.length; f++) {
        var opts = (Array.isArray(optsArray) && optsArray[f]) ? optsArray[f] : defaultOpts;
        vm.renderFrame(Object.assign({}, telems[f]), step, opts);
      }
      return gfx.takeBatch();
    },
    // Evolve VM state through already-exported frames without recording ops
    // (checkpoint resume). Measurement still runs so layout state matches.
    fastForward: function (telemArrayJSON, dt, optsArrayJSON) {
      if (!pkg || !vm) return 'no-package';
      var telems = JSON.parse(telemArrayJSON);
      var optsArray = JSON.parse(optsArrayJSON);
      var step = (typeof dt === 'number' && dt > 0) ? Math.min(0.1, dt) : (1 / 30);
      var defaultOpts = { dock: 2, pop: 0, modal: null, cardAnim: 1, standby: false };
      gfx.discard = true;
      try {
        for (var f = 0; f < telems.length; f++) {
          var opts = (Array.isArray(optsArray) && optsArray[f]) ? optsArray[f] : defaultOpts;
          vm.renderFrame(Object.assign({}, telems[f]), step, opts);
        }
      } finally {
        gfx.discard = false;
        gfx.frames = [];
        gfx.pendingMasks = [];
      }
      return 'ok';
    },
    stats: function () {
      if (!gfx) return '{}';
      return JSON.stringify({
        counts: gfx.counts, seqHash: gfx.seqHash,
        frames: gfx.frameCount, maskKinds: gfx.maskKinds
      });
    }
  };
})();
