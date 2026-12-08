/* at_console.js - 站内「高级设置 / AT 调试台」控制器
   通过 ext/atbridge（:9090 atweb 的 iframe 桥）访问 AT 接口，页面本身留在主站内 */
define(['ext/atbridge'], function (bridge) {
  'use strict';
  var T = { imei: null, band: null, cell: null, debug: null };

  function E(id) { return document.getElementById(id); }
  function present() { return !!E('at_console_page'); }
  function txt(id, v) { var e = E(id); if (e) { e.textContent = (v === undefined || v === null || v === '') ? '--' : String(v); } }
  function stopAll() {
    for (var k in T) { if (T[k]) { clearInterval(T[k]); T[k] = null; } }
  }

  /* ---------------- 连接状态 ---------------- */
  function setState(t, cls) {
    var el = E('atc_state'), dot = E('atc_dot');
    if (el) { el.textContent = t; }
    if (dot) { dot.className = 'at-dot' + (cls ? ' ' + cls : ''); }
  }
  function connectBridge(manual) {
    setState('AT 通道连接中…', '');
    bridge.connect(function (ok) {
      if (!present()) { return; }
      if (ok) {
        setState('AT 通道已连接（' + (bridge.state().origin || '') + '）', 'on');
        loadAll();
      } else {
        setState('AT 通道未连接：可点右侧「重试连接」或「打开独立页面」', 'err');
      }
    });
  }

  /* ---------------- 提示 ---------------- */
  function overlay(msg, ok) {
    var host = E('at_console_page') || document.body;
    var o = document.createElement('div');
    o.className = 'overlay';
    var c = document.createElement('div');
    c.className = 'overlay-content ' + (ok ? 'overlay-success' : 'overlay-error');
    c.textContent = msg;
    o.appendChild(c);
    host.appendChild(o);
    setTimeout(function () { if (o.parentNode) { o.parentNode.removeChild(o); } }, 2600);
  }

  function log(text, kind) {
    var el = E('at_result');
    if (!el) { return; }
    var ts = new Date().toLocaleTimeString();
    var head = '[ ' + ts + ' ]' + (kind === 'pending' ? ' 执行中…' : (kind === 'bad' ? ' 失败' : ''));
    el.value = head + '\n' + (text === undefined ? '' : text) + '\n\n' + el.value;
  }

  /* ---------------- AT 命令 ---------------- */
  function runAt() {
    var box = E('at_cmd');
    var cmd = box ? (box.value || '').trim() : '';
    if (!cmd) { return; }
    if (!/^at/i.test(cmd)) { log('命令必须以 AT 开头', 'bad'); return; }
    if (!bridge.state().ready) { log('AT 通道未连接', 'bad'); return; }
    log(cmd, 'pending');
    bridge.at(cmd, function (ok, text) {
      if (!something()) { return; }
      log(text || (ok ? '(空)' : '无响应'), ok ? 'ok' : 'bad');
    });
  }
  function something() { return present(); }

  /* ---------------- 频段 ---------------- */
  function bandsOf(t) {
    try { var j = JSON.parse(t); if (j && j.LTEBAND != null) { return String(j.LTEBAND).split(',').filter(function (x) { return !!x; }); } } catch (e) {}
    var m = /B\d+/g.exec(String(t || '')); return m ? String(t).match(/B\d+/g) : [];
  }
  function loadBand() {
    if (!E('band_selection') || !bridge.state().ready) { return; }
    bridge.get('GET_SUPPORT_BAND', function (ok, t1) {
      if (!present() || !E('band_selection')) { return; }
      if (!ok) { txt('current_lock_band', '未连接'); return; }
      var sup = bandsOf(t1);
      bridge.get('GET_LOCK_BAND', function (ok2, t2) {
        if (!present() || !E('band_selection')) { return; }
        var locked = ok2 ? bandsOf(t2) : [];
        txt('current_lock_band', locked.length ? locked.join(', ') : '未锁定');
        var box = E('band_selection');
        box.innerHTML = '';
        if (!sup.length) { box.innerHTML = '<span class="loading">未获取到支持的频段</span>'; return; }
        var wrap = document.createElement('div');
        wrap.className = 'band-container';
        sup.forEach(function (b) {
          var id = 'band_' + b;
          var cb = document.createElement('input');
          cb.type = 'checkbox'; cb.id = id; cb.className = 'band-checkbox'; cb.value = b;
          cb.checked = locked.indexOf(b) >= 0;
          var lb = document.createElement('label');
          lb.setAttribute('for', id); lb.className = 'band-label'; lb.textContent = b;
          wrap.appendChild(cb); wrap.appendChild(lb);
        });
        box.appendChild(wrap);
      });
    });
  }
  function loadResideBand() {
    if (!E('current_reside_band') || !bridge.state().ready) { return; }
    bridge.at('AT+ZBAND?', function (ok, text) {
      if (!present() || !E('current_reside_band')) { return; }
      if (!ok) { return; }
      var p = String(text).trim().split(',');
      if (p.length >= 2) { txt('current_reside_band', p[0] === '3' ? (p[1] === '255' ? '无驻留频段' : 'B' + p[1]) : ('非LTE模式 (' + p[0] + ')')); }
      else { txt('current_reside_band', String(text).trim() || '--'); }
    });
  }
  function lockBands() {
    var sel = [];
    var all = document.querySelectorAll('#at_console_page .band-checkbox:checked');
    for (var i = 0; i < all.length; i++) { sel.push(all[i].value); }
    if (!sel.length) { overlay('请至少选择一个频段', false); return; }
    if (!bridge.state().ready) { overlay('AT 通道未连接', false); return; }
    bridge.set('goformId=SET_LOCK_BAND&band_list=' + encodeURIComponent(sel.join(',')), function (ok, text) {
      var good = ok && /succes/i.test(String(text));
      overlay(good ? '频段锁定成功' : '频段锁定失败', good);
      if (good) { loadBand(); }
    });
  }

  /* ---------------- 小区 ---------------- */
  function loadCell() {
    if (!E('cell_lock_state') || !bridge.state().ready) { return; }
    bridge.get('GET_LOCK_CELL', function (ok, text) {
      if (!present() || !E('cell_lock_state')) { return; }
      if (!ok) { return; }
      var j = null;
      try { j = JSON.parse(text); } catch (e) { return; }
      if (!j) { return; }
      txt('current_band', j.band ? 'B' + j.band : '--');
      txt('current_arfcn', j.arfcn || '--');
      txt('current_pci', j.pci || '--');
      txt('cell_lock_state', j.CellLockState === '1' ? '已锁定' : (j.CellLockState === '0' ? '未锁定' : '--'));
      var parts = j.CellLockSet ? String(j.CellLockSet).split(',') : ['', ''];
      txt('locked_arfcn', parts[0] || '--');
      txt('locked_pci', (parts[1] && parts[1] !== '65535') ? parts[1] : '--');
    });
  }
  function setCell() {
    var a = E('lock_arfcn'), p = E('lock_pci'), en = E('lock_enable');
    var arfcn = a ? (a.value || '').trim() : '';
    var pci = p ? (p.value || '').trim() : '';
    var enable = en ? en.value : '1';
    if (enable === '1' && !/^\d+$/.test(arfcn)) { overlay('锁定频点需要填写数字', false); return; }
    if (enable === '1' && pci && !/^\d{1,3}$/.test(pci)) { overlay('请输入正确的小区ID', false); return; }
    if (!bridge.state().ready) { overlay('AT 通道未连接', false); return; }
    bridge.set('goformId=SET_LOCK_CELL&lc=' + enable + '&arfcn=' + encodeURIComponent(arfcn) + '&pci=' + encodeURIComponent(pci), function (ok, text) {
      var good = ok && /succes/i.test(String(text));
      overlay(good ? '小区锁定设置成功' : '小区锁定设置失败', good);
      if (good) { loadCell(); }
    });
  }

  /* ---------------- IMEI ---------------- */
  function loadImei() {
    if (!E('current_imei') || !bridge.state().ready) { return; }
    bridge.get('imei', function (ok, text) {
      if (!present() || !E('current_imei')) { return; }
      if (!ok) { return; }
      var j = null;
      try { j = JSON.parse(text); } catch (e) {}
      if (j && j.imei) { txt('current_imei', j.imei); }
    });
  }
  function changeImei() {
    var box = E('imei');
    var v = box ? (box.value || '').trim() : '';
    if (!/^\d{15}$/.test(v)) { overlay('IMEI 必须是 15 位数字', false); return; }
    if (!bridge.state().ready) { overlay('AT 通道未连接', false); return; }
    bridge.set('goformId=SET_IMEI_NUM&imei=' + v, function (ok, text) {
      var good = ok && /success/i.test(String(text));
      overlay(good ? 'IMEI 修改成功，请重启设备' : 'IMEI 修改失败', good);
      if (good) { loadImei(); }
    });
  }

  /* ---------------- 调试模式 ---------------- */
  function loadDebug() {
    if (!E('debug_status') || !bridge.state().ready) { return; }
    bridge.at('AT+ZMODE?', function (ok, text) {
      if (!present() || !E('debug_status')) { return; }
      if (!ok) { return; }
      var on = /^\s*1/.test(String(text));
      var el = E('debug_status');
      el.textContent = on ? '已开启' : '已关闭';
      el.className = 'span8 debug-status ' + (on ? 'status-on' : 'status-off');
    });
  }
  function setDebug(enable) {
    if (!bridge.state().ready) { overlay('AT 通道未连接', false); return; }
    bridge.set('goformId=SET_DEVICE_MODE&debug_enable=' + enable, function () {
      overlay('设置成功，设备将自动重启', true);
    });
  }

  /* ---------------- 加载 / 定时 ---------------- */
  function loadAll() {
    if (!present()) { return; }
    loadImei(); loadBand(); loadCell(); loadDebug(); loadResideBand();
  }
  function ensureTimers() {
    if (!present()) { stopAll(); return; }
    if (!T.imei) { T.imei = setInterval(loadImei, 20000); }
    if (!T.band) { T.band = setInterval(function () { loadBand(); loadResideBand(); }, 15000); }
    if (!T.cell) { T.cell = setInterval(loadCell, 15000); }
    if (!T.debug) { T.debug = setInterval(loadDebug, 20000); }
  }

  function bind() {
    var page = E('at_console_page');
    if (!page || page.getAttribute('data-bound') === '1') { return; }
    page.setAttribute('data-bound', '1');

    /* 页签 */
    var tabs = page.querySelectorAll('.tab');
    for (var i = 0; i < tabs.length; i++) {
      tabs[i].onclick = function () {
        var id = this.getAttribute('data-tab');
        var all = page.querySelectorAll('.tab');
        for (var k = 0; k < all.length; k++) { all[k].className = 'tab'; }
        this.className = 'tab active';
        var cs = page.querySelectorAll('.tab-content');
        for (var m = 0; m < cs.length; m++) { cs[m].className = 'tab-content'; }
        var box = E(id);
        if (box) { box.className = 'tab-content active'; }
        if (id === 'band-tab') { loadBand(); loadResideBand(); }
        if (id === 'cell-tab') { loadCell(); }
        if (id === 'imei-tab') { loadImei(); }
        if (id === 'debug-tab') { loadDebug(); }
      };
    }
    /* 按钮 */
    var on = function (id, fn) { var e = E(id); if (e) { e.onclick = fn; } };
    on('btn_at_run', runAt);
    on('clear-result', function () { var r = E('at_result'); if (r) { r.value = ''; } });
    on('btn_lock_bands', lockBands);
    on('btn_set_cell', setCell);
    on('btn_change_imei', changeImei);
    on('btn_debug_on', function () { setDebug(1); });
    on('btn_debug_off', function () { setDebug(0); });
    on('atc_retry', function () { connectBridge(); });
    on('atc_open', function () {
      window.open(window.location.protocol + '//' + window.location.hostname + ':9090/at.html', '_blank');
    });
    /* AT 输入框回车 */
    var box = E('at_cmd');
    if (box) {
      box.onkeydown = function (ev) { if ((ev.keyCode || ev.which) === 13) { runAt(); return false; } };
    }
    /* 常用命令：点击即填入并立即执行 */
    var chips = page.querySelectorAll('.at-cmd');
    for (var n = 0; n < chips.length; n++) {
      chips[n].onclick = function () {
        var cmd = this.getAttribute('data-cmd') || '';
        var b = E('at_cmd');
        if (b) { b.value = cmd; b.focus(); }
        runAt();
      };
    }
    /* IMEI 只允许数字 */
    var im = E('imei');
    if (im) { im.oninput = function () { this.value = String(this.value).replace(/\D/g, '').slice(0, 15); }; }
  }

  function init() {
    bind();
    if (!present()) { return; }
    connectBridge();
    ensureTimers();
    if (!window.__atcTimer) {
      window.__atcTimer = setInterval(function () {
        if (!present()) { stopAll(); return; }
        ensureTimers();
      }, 3000);
    }
  }

  return { init: init };
});
