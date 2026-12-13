/* atbridge.js - AT 桥客户端（跨端口 :9090 的 atweb），postMessage 通信 */
define(function () {
  var STATE = { ready: false, origin: '', error: '', trying: '' };
  var TOKEN = 'atb' + Math.random().toString(36).slice(2) + Date.now().toString(36);
  var iframe = null, seq = 0, waiters = {}, connectCb = null, probeTimer = null;
  var MANUAL_KEY = 'atb_origin';

  function log(msg) { if (window.console && console.log) { console.log('[atbridge] ' + msg); } }

  function makeFrame(origin) {
    removeFrame();
    var f = document.createElement('iframe');
    f.id = 'atbridge_frame';
    f.setAttribute('aria-hidden', 'true');
    f.style.cssText = 'position:absolute;width:0;height:0;border:0;left:-9999px;top:-9999px;';
    f.src = origin + '/at_bridge.html#' + TOKEN;
    document.body.appendChild(f);
    iframe = f;
    return f;
  }
  function removeFrame() {
    if (iframe && iframe.parentNode) { iframe.parentNode.removeChild(iframe); }
    iframe = null;
  }

  function candidates() {
    var list = [];
    try {
      var saved = window.localStorage && window.localStorage.getItem(MANUAL_KEY);
      if (saved) { list.push(saved.replace(/\/+$/, '')); }
    } catch (e) {}
    var proto = window.location.protocol === 'https:' ? 'https:' : 'http:';
    list.push(proto + '//192.168.0.1:9090');
    list.push(proto + '//' + window.location.hostname + ':9090');
    var seen = {}, out = [];
    for (var i = 0; i < list.length; i++) { if (!seen[list[i]]) { seen[list[i]] = 1; out.push(list[i]); } }
    return out;
  }

  function onMessage(e) {
    var d = e.data;
    if (typeof d === 'string') { try { d = JSON.parse(d); } catch (err) { return; } }
    if (!d || typeof d !== 'object') { return; }
    if (d.t === 'ready') {
      STATE.ready = true; STATE.error = ''; STATE.origin = e.origin || STATE.trying || '';
      log('connected: ' + e.origin);
      if (probeTimer) { clearTimeout(probeTimer); probeTimer = null; }
      if (connectCb) { var cb = connectCb; connectCb = null; cb(true, STATE); }
      return;
    }
    if (d.id && waiters[d.id]) {
      var w = waiters[d.id]; delete waiters[d.id];
      if (w.timer) { clearTimeout(w.timer); }
      w.cb(!!d.ok, d.text === undefined ? '' : d.text, d.code);
    }
  }
  window.addEventListener('message', onMessage, false);

  function connect(cb) {
    if (STATE.ready) { cb(true, STATE); return; }
    var list = candidates();
    var idx = 0;
    if (connectCb) { connectCb = null; }
    connectCb = cb;
    function tryNext() {
      if (idx >= list.length) {
        STATE.ready = false; STATE.error = 'NO_BRIDGE';
        var c = connectCb; connectCb = null;
        if (probeTimer) { clearTimeout(probeTimer); probeTimer = null; }
        if (c) { c(false, STATE); }
        return;
      }
      var origin = list[idx++];
      STATE.trying = origin;
      makeFrame(origin);
      if (probeTimer) { clearTimeout(probeTimer); }
      probeTimer = setTimeout(function () {
        if (STATE.ready) { return; }
        log('no answer from ' + origin + ', next');
        tryNext();
      }, 10000);
    }
    tryNext();
  }

  function connectManual(origin, cb) {
    origin = (origin || '').replace(/\/+$/, '');
    if (!/^https?:\/\/[A-Za-z0-9_.\-]+(:\d{1,5})?$/.test(origin)) { STATE.ready = false; STATE.error = 'BAD_ORIGIN'; if (cb) { cb(false, STATE); } return; }
    try { if (window.localStorage) { window.localStorage.setItem(MANUAL_KEY, origin); } } catch (e) {}
    STATE.ready = false;
    connect(cb);
  }

  function send(type, payload, cb) {
    if (!STATE.ready) { cb(false, 'ATBRIDGE_OFFLINE'); return; }
    var id = 'q' + (++seq);
    waiters[id] = { cb: cb, timer: setTimeout(function () {
      if (waiters[id]) { delete waiters[id]; cb(false, 'TIMEOUT'); }
    }, 12000) };
    var msg = { id: id, t: type };
    if (type === 'at') { msg.c = payload; }
    if (type === 'get') { msg.c = payload; }
    if (type === 'set') { msg.q = payload; }
    msg.token = TOKEN;
    try { iframe.contentWindow.postMessage(JSON.stringify(msg), '*'); }
    catch (e) { delete waiters[id]; cb(false, 'POST_FAILED'); }
  }

  return {
    connect: connect,
    connectManual: connectManual,
    state: function () { return STATE; },
    at: function (cmd, cb) { send('at', cmd, cb); },
    get: function (cmd, cb) { send('get', cmd, cb); },
    set: function (query, cb) { send('set', query, cb); }
  };
});
