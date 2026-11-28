// Redpencil Phone — soft but loud incoming-call ringtone (bell chime).
// Replaces the 'ring' sound of playTone(); all other sounds stay as they were.
(function () {
  var original = window.playTone;
  var out = null;
  function output(ctx) {
    if (!out || out.context !== ctx) {
      var comp = ctx.createDynamicsCompressor(); // keeps it loud without harsh clipping
      comp.threshold.value = -12; comp.knee.value = 20; comp.ratio.value = 6;
      comp.attack.value = 0.003; comp.release.value = 0.25;
      var master = ctx.createGain(); master.gain.value = 1.0;
      comp.connect(master); master.connect(ctx.destination);
      out = comp;
    }
    return out;
  }
  // One soft bell note: sine tone + gentle overtones, quick attack, long smooth fade.
  function bell(ctx, t0, freq, vol, dur) {
    var g = ctx.createGain();
    g.gain.setValueAtTime(0.0001, t0);
    g.gain.exponentialRampToValueAtTime(vol, t0 + 0.015);
    g.gain.exponentialRampToValueAtTime(0.0001, t0 + dur);
    g.connect(output(ctx));
    [[1, 1], [2, 0.3], [3, 0.08], [4.2, 0.04]].forEach(function (p) {
      var o = ctx.createOscillator(); o.type = 'sine'; o.frequency.value = freq * p[0];
      var a = ctx.createGain(); a.gain.value = p[1];
      o.connect(a); a.connect(g);
      o.start(t0); o.stop(t0 + dur + 0.05);
      toneNodes.push(o);
    });
  }
  window.playTone = function (kind) {
    if (kind !== 'ring') return original(kind);
    stopTone();
    try {
      var ctx = getCtx();
      var notes = [659.25, 783.99, 1046.5, 783.99]; // E5 G5 C6 G5 — a gentle rising chime
      var ring = function () {
        var t = ctx.currentTime + 0.05;
        notes.forEach(function (f, i) { bell(ctx, t + i * 0.22, f, 0.7, 1.4); });
        notes.forEach(function (f, i) { bell(ctx, t + 1.1 + i * 0.22, f, 0.6, 1.4); });
        if (navigator.vibrate) navigator.vibrate([600, 300, 600]);
      };
      ring();
      toneTimer = setInterval(ring, 3600);
    } catch (e) { try { original(kind); } catch (e2) {} }
  };
})();

// The same chime, made once as a normal sound file (WAV) and played without the Web Audio engine,
// which phones can pause until the screen is touched (that made the ring silent with the app open).
var RP_RING = (function () {
  var cache = null;
  function make() {
    var sr = 22050, n = Math.round(sr * 3.6), y = new Float32Array(n);
    function bell(t0, f, vol, dur) {
      var i0 = Math.round(t0 * sr), m = Math.round((dur + 0.05) * sr);
      for (var k = 0; k < m && i0 + k < n; k++) {
        var t = k / sr, env;
        if (t > dur) env = 0;
        else if (t < 0.015) env = 0.0001 * Math.pow(vol / 0.0001, t / 0.015);
        else env = vol * Math.pow(0.0001 / vol, (t - 0.015) / (dur - 0.015));
        var w = 2 * Math.PI * f * t;
        y[i0 + k] += env * (Math.sin(w) + 0.3 * Math.sin(2 * w) + 0.08 * Math.sin(3 * w) + 0.04 * Math.sin(4.2 * w));
      }
    }
    var notes = [659.25, 783.99, 1046.5, 783.99];
    notes.forEach(function (f, i) { bell(0.05 + i * 0.22, f, 0.7, 1.4); });
    notes.forEach(function (f, i) { bell(1.15 + i * 0.22, f, 0.6, 1.4); });
    var peak = 0, i, th = Math.tanh(1.6);
    for (i = 0; i < n; i++) { y[i] = Math.tanh(y[i] * 1.6) / th; peak = Math.max(peak, Math.abs(y[i])); }
    var fade = Math.round(0.05 * sr);
    var buf = new ArrayBuffer(44 + n * 2), v = new DataView(buf);
    function s(o, str) { for (var j = 0; j < str.length; j++) v.setUint8(o + j, str.charCodeAt(j)); }
    s(0, 'RIFF'); v.setUint32(4, 36 + n * 2, true); s(8, 'WAVE'); s(12, 'fmt ');
    v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, 1, true); v.setUint32(24, sr, true);
    v.setUint32(28, sr * 2, true); v.setUint16(32, 2, true); v.setUint16(34, 16, true); s(36, 'data'); v.setUint32(40, n * 2, true);
    for (i = 0; i < n; i++) {
      var g = (y[i] / peak) * 0.89 * (i >= n - fade ? (n - i) / fade : 1);
      v.setInt16(44 + i * 2, Math.max(-32767, Math.min(32767, Math.round(g * 32767))), true);
    }
    var bytes = new Uint8Array(buf), bin = '';
    for (i = 0; i < bytes.length; i += 8192) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
    return btoa(bin);
  }
  return function () { if (!cache) cache = make(); return cache; };
})();
(function () {
  var webRing = window.playTone, baseStop = window.stopTone, el = null;
  function isAndroid() { try { return Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android'; } catch (e) { return false; } }
  function audioRing() {
    try {
      if (!el) { el = new Audio('data:audio/wav;base64,' + RP_RING()); el.loop = true; }
      el.currentTime = 0; el.volume = 1;
      var p = el.play();
      if (p && p.catch) p.catch(function () { webRing('ring'); });
      if (navigator.vibrate) navigator.vibrate([600, 300, 600]);
    } catch (e) { webRing('ring'); }
  }
  window.playTone = function (kind) {
    if (kind !== 'ring') return webRing(kind);
    window.stopTone();
    var P = window.RPN;
    if (isAndroid() && P && P.ringStart) {
      // Android plays it as a real ringtone: ringer volume, and vibrate-only when the phone is on vibrate
      P.ringStart({ data: RP_RING() }).then(function (r) { if (r && r.skipped) return; if (!r || !r.native) audioRing(); }).catch(audioRing);
      return;
    }
    audioRing();
  };
  window.stopTone = function () {
    baseStop();
    if (el) { try { el.pause(); } catch (e) {} }
    var P = window.RPN;
    if (P && P.ringStop) { try { P.ringStop(); } catch (e) {} }
  };
  // prepare the sound in advance, so the first ring starts instantly
  setTimeout(function () { try { RP_RING(); } catch (e) {} }, 3000);
})();
