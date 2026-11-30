// Redpencil Phone — call audio and gateway support (loaded after features.js).
// 1. Makes sure the other person's voice actually plays: unmutes, retries playback, and shows a
//    "Tap to hear" button if the device blocks it.
// 2. Android: puts the phone in call-audio mode with a real Speaker / Earpiece switch, so voice
//    isn't lost on a silent media volume.
// 3. Warns when no voice packets arrive at all (network needs the relay server).
// 4. Fills in the Redpencil gateway address for the SIP line, so staff only type extension + password.
(function () {
  var A = $('#remoteAudio'), V = $('#remoteVideo');
  var NATIVE = typeof RPN !== 'undefined' && !!RPN && !!RPN.callAudio;
  var HOST = window.RP_GATEWAY_HOST || '';

  /* ---------- reliable playback of the remote voice ---------- */
  var tapBtn = null;
  function hideTap() { if (tapBtn) { tapBtn.remove(); tapBtn = null; } }
  function showTap() {
    if (tapBtn || !S.call) return;
    tapBtn = document.createElement('button');
    tapBtn.className = 'btn';
    tapBtn.textContent = '🔊 Tap to hear the call';
    tapBtn.style.cssText = 'position:absolute;left:50%;top:42%;transform:translateX(-50%);z-index:20;padding:14px 22px;font-size:16px';
    tapBtn.onclick = function () { play(A, true); play(V, true); hideTap(); };
    $('#call').appendChild(tapBtn);
  }
  function play(el, fromTap) {
    if (!el || !el.srcObject) return;
    el.muted = false;
    if (!(el.volume > 0)) el.volume = 1;
    if (!el.paused && !fromTap) return;
    var p = el.play();
    if (p && p.then) p.then(hideTap).catch(function () { if (!fromTap) showTap(); });
  }
  var _attach = window.attachRemote;
  window.attachRemote = function (stream) {
    _attach(stream);
    play(A); play(V);
  };
  [A, V].forEach(function (el) {
    el.addEventListener('pause', function () { if (S.call && !S.call.ended && el.srcObject) setTimeout(function () { play(el); }, 300); });
  });

  /* ---------- Android: call audio mode, speaker / earpiece ---------- */
  function spkPref() { try { var v = localStorage.getItem('rp_spk'); return v === null ? true : v === '1'; } catch (e) { return true; } }
  function route(c) { nat('callAudio', { on: true, speaker: !!c.speaker }); }
  if (NATIVE) {
    var spkBtn = $('#cSpk');
    spkBtn.lastChild.textContent = 'Speaker';
    var _open = window.openCallUI;
    window.openCallUI = function (c, txt) {
      _open(c, txt);
      if (c.speaker === undefined) c.speaker = c.video ? true : spkPref();
      spkBtn.classList.toggle('on', !!c.speaker);
    };
    var _active = window.markActive;
    window.markActive = function (c) { var was = c.status; _active(c); if (was !== 'active') route(c); };
    var _end = window.endLocal;
    window.endLocal = function (c, msg, result) { var had = c && !c.ended; _end(c, msg, result); if (had && !S.call) nat('callAudio', { on: false }); };
    spkBtn.onclick = function () {
      var c = S.call; if (!c) return;
      c.speaker = !c.speaker;
      try { localStorage.setItem('rp_spk', c.speaker ? '1' : '0'); } catch (e) {}
      spkBtn.classList.toggle('on', c.speaker);
      if (c.status === 'active') route(c);
      toast(c.speaker ? 'Loudspeaker' : 'Earpiece — hold the phone to your ear');
    };
  }

  /* ---------- watch the call: is voice arriving? ---------- */
  setInterval(function () {
    var c = S.call;
    if (!c || c.ended || c.status !== 'active') return;
    if (!c.video || !V.srcObject) play(A);
    var pc = c.pc || (c.session && c.session.connection);
    if (!pc || !pc.getStats) return;
    pc.getStats().then(function (r) {
      var bytes = 0;
      r.forEach(function (s) { if (s.type === 'inbound-rtp' && (s.kind || s.mediaType) === 'audio') bytes += s.bytesReceived || 0; });
      var secs = (Date.now() - (c.startedAt || Date.now())) / 1000;
      if (bytes > 0) { c._rpVoice = true; return; }
      if (secs > 8 && !c._rpVoice && !c._rpWarned) {
        c._rpWarned = true;
        toast(HOST ? 'No voice is reaching this phone yet — the network is slow or blocked.' : 'No voice is reaching this device. This network needs the relay server (Settings → Call quality).', 7000);
      }
    }).catch(function () {});
  }, 2000);

  /* ---------- SIP line through the Redpencil gateway ---------- */
  if (HOST) {
    var wss = 'wss://' + HOST + '/ws';
    $('#sipWss').placeholder = wss;
    $('#sipUri').placeholder = 'Your gateway extension, e.g. 201';
    var card = $('#sipSave').closest('.card');
    var hint = card.querySelector('p.muted');
    if (hint) hint.textContent = 'Outside calls go through the Redpencil gateway. Enter only your gateway extension (e.g. 201) and its password from your administrator, then tap Save. Saved only on this device.';
    var _save = $('#sipSave').onclick;
    $('#sipSave').onclick = function (e) {
      if (!$('#sipWss').value.trim()) $('#sipWss').value = wss;
      var u = $('#sipUri').value.trim().replace(/^sips?:/i, '');
      if (u && u.indexOf('@') < 0) { $('#sipUri').value = 'sip:' + u + '@' + HOST; if (!$('#sipUser').value.trim()) $('#sipUser').value = u; }
      return _save.call(this, e);
    };
  }
})();
