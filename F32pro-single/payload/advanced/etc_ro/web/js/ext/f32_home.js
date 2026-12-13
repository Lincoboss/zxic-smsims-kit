/* f32_home.js - 中兴 F32 Pro 首页数据源（SIM卡与网络 / 状态信息 / 网络连接）
   普通字段走主站 :80 /goform/goform_get_cmd_process（同源）
   频段 / QCI / 签约速率走 AT 桥（:9090 atweb，iframe + postMessage） */
define(['ext/atbridge'], function (bridge) {
  /* === beautify: CPU / ?? ??????? /sysstat.json???? === */
  var SYS = { cpu: 0, mem: 0, memtotal: 0, memavail: 0 };
  function loadSys() {
    try {
      var x = new XMLHttpRequest();
      x.onreadystatechange = function () {
        if (x.readyState === 4 && x.status === 200) {
          try {
            var j = JSON.parse(x.responseText);
            if (typeof j.cpu === 'number') { SYS.cpu = j.cpu; SYS.mem = j.mem; SYS.memtotal = j.memtotal; SYS.memavail = j.memavail; }
            var eCpu = document.getElementById('hm_signal');
            if (eCpu && j.cpu !== undefined && j.cpu !== null && !isNaN(j.cpu)) { eCpu.textContent = j.cpu + '%'; eCpu.title = 'CPU\u5360\u7528 ' + j.cpu + '%'; }
            var eMem = document.getElementById('hm_sta');
            if (eMem && j.mem !== undefined && j.mem !== null && !isNaN(j.mem)) { eMem.textContent = j.mem + '%'; }
          } catch (e) {}
        }
      };
      x.open('GET', '/sysstat.json?_=' + new Date().getTime(), true);
      x.send();
    } catch (e) {}
  }
  loadSys(); setInterval(loadSys, 5000);

  'use strict';
  var CORE = 'modem_main_state,pin_status,ppp_status,network_type,network_provider,signalbar,realtime_time,sta_count,m_sta_count';
  var INFO = 'imei,sim_iccid,sim_imsi,model_name,SSID1,lan_ipaddr,wifi_mac,wan_ipaddr,wa_version,cr_version,hardware_version,lte_rsrp';

  var SIM_TXT = {
    modem_init_complete: ['就绪', 'ok'],
    modem_sim_undetected: ['未检测到SIM卡', 'bad'],
    modem_sim_destroy: ['SIM卡失效', 'bad'],
    modem_waitpin: ['等待PIN码', 'mid'],
    modem_waitpuk: ['等待PUK码', 'mid'],
    modem_imsi_waitnck: ['网络锁定', 'mid'],
    modem_undetected: ['模块未就绪', 'mid'],
    modem_detected: ['模块就绪中', 'mid'],
    modem_sim_state: ['读卡中', 'mid'],
    modem_handover: ['切换中', 'mid'],
    modem_online: ['已注册', 'ok'],
    modem_offline: ['未注册', 'mid']
  };
  var PPP_TXT = { ppp_connected: ['已连接', 'ok'], ppp_disconnected: ['未连接', 'na'], ppp_connecting: ['连接中', 'mid'], ppp_disconnecting: ['断开中', 'mid'] };

  var timerCore = null, timerInfo = null, timerAt = null, timerReconnect = null;
  var atDead = 0, qosIdx = 0, qosCmd = null, lastBand = '', capDl = '', capUl = '';
  var firstAtTry = Date.now();
  var QOS_CMDS = ['AT+CGEQOSRDP=1', 'AT+CGEQOSRDP?', 'AT+ZQCI?', 'AT+CGEQREQ=1', 'AT+CGEQOS=1'];

  function E(id) { return document.getElementById(id); }
  function set(id, text) {
    var el = E(id);
    if (!el) { return; }
    var v = (text === undefined || text === null || text === '') ? '--' : String(text);
    if (el.textContent !== v) { el.textContent = v; }
  }
  function cls(id, name) { var el = E(id); if (el) { el.className = name; } }
  function clean(v) { return (v === undefined || v === null) ? '' : String(v).trim(); }
  function na(v) { return (v === '' || v === undefined || v === null) ? '' : v; }

  /* ---------- 中文化 ---------- */
  function cnOper(s) {
    var t = clean(s);
    if (/unicom|cucc|联通/i.test(t)) { return '中国联通'; }
    if (/mobile|cmcc|移动/i.test(t)) { return '中国移动'; }
    if (/telecom|ctcc|电信/i.test(t)) { return '中国电信'; }
    if (/broadnet|cbn|广电/i.test(t)) { return '中国广电'; }
    return t;
  }
  function cnType(s) {
    var t = clean(s).toLowerCase();
    if (!t) { return ''; }
    if (t.indexOf('limited') >= 0) { return '受限服务'; }
    if (t.indexOf('no_service') >= 0 || t.indexOf('no service') >= 0) { return '无服务'; }
    if (t.indexOf('nr') >= 0 || t.indexOf('5g') >= 0) { return '5G'; }
    if (t.indexOf('lte') >= 0 || t.indexOf('fdd') >= 0 || t.indexOf('tdd') >= 0 || t.indexOf('4g') >= 0) { return '4G'; }
    if (t.indexOf('hspa') >= 0 || t.indexOf('umts') >= 0 || t.indexOf('wcdma') >= 0 || t.indexOf('hsdpa') >= 0 || t.indexOf('3g') >= 0) { return '3G'; }
    if (t.indexOf('edge') >= 0 || t.indexOf('gprs') >= 0 || t.indexOf('gsm') >= 0 || t.indexOf('2g') >= 0) { return '2G'; }
    return clean(s);
  }
  function operMnc(s) {
    var t = clean(s);
    if (t.indexOf('46001') >= 0 || t.indexOf('46006') >= 0) { return '中国联通'; }
    if (t.indexOf('46000') >= 0 || t.indexOf('46002') >= 0 || t.indexOf('46004') >= 0 || t.indexOf('46007') >= 0 || t.indexOf('46008') >= 0) { return '中国移动'; }
    if (t.indexOf('46003') >= 0 || t.indexOf('46005') >= 0 || t.indexOf('46011') >= 0 || t.indexOf('46012') >= 0) { return '中国电信'; }
    return '';
  }
  /* kbps -> 1000M / 100M / 1.5M */
  function fmtCap(kbps) {
    var n = parseInt(kbps, 10);
    if (isNaN(n) || n <= 0) { return ''; }
    var m = n / 1000, r = Math.round(m);
    if (r >= 1 && Math.abs(m - r) / r <= 0.05) { return r + 'M'; }
    if (m >= 100) { return r + 'M'; }
    if (m >= 10) { return (Math.round(m * 10) / 10) + 'M'; }
    return (Math.round(m * 100) / 100) + 'M';
  }
  function capOf(v) {
    var n = parseInt(v, 10);
    if (isNaN(n) || n <= 0) { return ''; }
    return n;
  }

  /* ---------- 同源取数（:80） ---------- */
  function get(url, cb) {
    try {
      var x = new XMLHttpRequest();
      x.open('GET', url, true);
      try { x.timeout = 8000; } catch (e) {}
      x.onreadystatechange = function () {
        if (x.readyState === 4) {
          var d = null;
          try { d = JSON.parse(x.responseText); } catch (e2) { d = null; }
          cb(d && !d.errorType ? d : null);
        }
      };
      x.onerror = x.ontimeout = function () { cb(null); };
      x.send();
    } catch (e) { cb(null); }
  }
  function poll(cmd, cb) {
    get('/goform/goform_get_cmd_process?multi_data=1&cmd=' + encodeURIComponent(cmd) + '&_=' + new Date().getTime(), cb);
  }

  /* ---------- 渲染 ---------- */
  function renderCore(d) {
    var sim = clean(d.modem_main_state);
    var st = SIM_TXT[sim] || (sim ? [sim, 'mid'] : ['--', 'na']);
    var chip = E('hm_sim_state');
    if (chip) { chip.textContent = st[0]; chip.className = 'hm-chip hm-tag hm-tag-' + st[1]; }

    var ppp = clean(d.ppp_status);
    var pt = PPP_TXT[ppp] || (ppp ? [ppp, 'na'] : ['--', 'na']);
    var tag = E('hm_net_type');
    if (tag) { tag.textContent = pt[0]; tag.className = 'hm-tag hm-tag-' + pt[1]; }

    var t = cnType(d.network_type);
    var op = cnOper(d.network_provider) || operMnc(d.network_provider);
    var sub = E('hm_oper');
    if (sub) {
      var txt;
      if (!op && !t) { txt = '--'; }
      else if (op && t) { txt = op + ' · ' + t; }
      else { txt = op || t; }
      sub.textContent = txt;
    }

    var eCpu2 = E('hm_signal');
    if (eCpu2) { eCpu2.textContent = (SYS.cpu || SYS.cpu === 0) ? (SYS.cpu + '%') : '--'; eCpu2.title = 'CPU占用 ' + (SYS.cpu || 0) + '%'; }

    var sc = parseInt(clean(d.sta_count) || '0', 10) + parseInt(clean(d.m_sta_count) || '0', 10);
    set('hm_sta', SYS.mem + '%');
    set('hm_sta_count', (isNaN(sc) ? 0 : sc) + ' 台');
    var hint = E('hm_sta_hint');
    if (hint) { hint.className = sc > 0 ? 'hm-hint' : 'hm-hint on'; hint.textContent = sc > 0 ? '' : '暂无设备接入'; }
  }

  function renderInfo(d) {
    set('hm_imei', na(clean(d.imei)));
    set('hm_iccid', na(clean(d.sim_iccid)));
    set('hm_imsi', na(clean(d.sim_imsi)));
    set('hm_ssid', na(clean(d.SSID1)));
    set('hm_model', na(clean(d.model_name)));
    set('hm_webver', na(clean(d.wa_version)));
    set('hm_mac', na(clean(d.wifi_mac)));
    set('hm_wanip', na(clean(d.wan_ipaddr)));
    set('hm_lanip', na(clean(d.lan_ipaddr)));
    set('hm_wifimac', na(clean(d.wifi_mac)));
    set('hm_rsrp', (clean(d.lte_rsrp) ? (clean(d.lte_rsrp) + ' dBm') : '--'));
  }

  function renderSimHint() {
    var el = E('hm_sim_hint');
    if (!el) { return; }
    var sim = E('hm_sim_state');
    var st = sim ? sim.textContent : '';
    var noSim = (st === '未检测到SIM卡' || st === 'SIM卡失效');
    var noAt = (!bridge.state().ready && Date.now() - firstAtTry > 12000);
    if (noSim) {
      el.innerHTML = '未识别到 SIM 卡，签约速率 / QCI / 频段暂不可用';
      el.className = 'hm-hint on';
    } else if (noAt) {
      el.innerHTML = 'AT 通道未连接：QCI / 频段 / 签约速率不可用。'
        + '<a class="hm-hint-a" target="_blank" href="http://' + location.hostname + ':9090/">点此直连 AT 接口</a>';
      el.className = 'hm-hint on';
    } else if (el.className.indexOf('on') >= 0) {
      el.textContent = '';
      el.className = 'hm-hint';
    }
  }

  /* ---------- AT 桥（QCI / 签约速率 / 频段） ---------- */
  function parseQos(text) {
    var res = { qci: null, dl: null, ul: null };
    if (!text) { return res; }
    var t = String(text);
    if (/^\s*ERROR/i.test(t)) { return res; }
    var lines = t.split(/\r?\n/);
    for (var i = 0; i < lines.length; i++) {
      var ln = lines[i].trim();
      if (!ln || ln === 'OK' || /^(ERROR|NO CARRIER|BUSY|CMS ERROR)/i.test(ln)) { continue; }
      var raw = ln.replace(/^\+[A-Za-z0-9_]*\s*:\s*/, '');
      if (!/^[-0-9"',\s]+$/.test(raw)) { continue; }
      var flat = raw.replace(/"/g, ' ').split(',');
      var nums = [];
      for (var q = 0; q < flat.length; q++) {
        var v2 = parseInt(String(flat[q]).trim(), 10);
        nums.push(isNaN(v2) ? null : v2);
      }
      if (nums.length >= 2 && nums[1] !== null && nums[1] >= 1 && nums[1] <= 255) { res.qci = nums[1]; }
      if (nums.length >= 6 && nums[4] > 0 && nums[5] > 0) { res.dl = nums[4]; res.ul = nums[5]; }
      else {
        var pos = [];
        for (var k = 2; k < nums.length; k++) { if (nums[k] !== null && nums[k] > 0) { pos.push(nums[k]); } }
        if (pos.length >= 2) { res.dl = pos[pos.length - 2]; res.ul = pos[pos.length - 1]; }
        else if (pos.length === 1) { res.dl = pos[0]; }
      }
      if (res.qci !== null || res.dl || res.ul) { return res; }
    }
    var m2 = /QCI[^0-9]{0,6}(\d{1,3})/i.exec(t);
    if (m2) { var n2 = parseInt(m2[1], 10); if (n2 >= 1 && n2 <= 255) { res.qci = n2; } }
    return res;
  }
  function renderCaps() {
    var dl = E('hm_cap_dl'), ul = E('hm_cap_ul');
    if (dl) { dl.textContent = capDl || '--'; }
    if (ul) { ul.textContent = capUl || '--'; }
  }
  function pollBand() {
    if (document.hidden || !E('hm_sim_card') || !bridge.state().ready) { return; }
    bridge.get('GET_LOCK_CELL', function (ok, text) {
      if (!ok || !text) { return; }
      var low = String(text).toLowerCase();
      var b = '';
      var m = /"band"\s*:\s*"?([0-9]+)"?/.exec(String(text));
      if (m && m[1]) { b = 'B' + m[1]; }
      else if (low.indexOf('lte') >= 0 || low.indexOf('band') >= 0) { b = '--'; }
      var elB = E('hm_band');
      if (b && (b !== lastBand || !elB || (elB.textContent || '') !== b)) {
        lastBand = b;
        if (elB) { elB.textContent = b; }
      }
      /* arfcn / pci 存到 title 里备查 */
      var arfcn = /"arfcn"\s*:\s*"?([0-9]+)"?/.exec(String(text));
      var pci = /"pci"\s*:\s*"?([0-9]+)"?/.exec(String(text));
      var elb = E('hm_band');
      if (elb) { elb.title = '频段 ' + (lastBand || '--') + (arfcn ? ' · ARFCN ' + arfcn[1] : '') + (pci ? ' · PCI ' + pci[1] : ''); }
    });
  }
  function pollQos() {
    if (document.hidden || !E('hm_sim_card') || !bridge.state().ready) { return; }
    if (atDead && Date.now() - atDead < 300000) { return; }
    var sim = E('hm_sim_state');
    if (sim && (sim.textContent === '未检测到SIM卡' || sim.textContent === 'SIM卡失效')) { renderCaps(); return; }
    var list = qosCmd ? [qosCmd].concat(QOS_CMDS) : QOS_CMDS;
    var idx = 0;
    function step() {
      if (idx >= list.length) {
        if (!qosCmd) { atDead = Date.now(); }
        renderCaps();
        return;
      }
      var cmd = list[idx++];
      bridge.at(cmd, function (ok, text) {
        if (!ok) {            /* 桥断 / 超时：本轮作废，5 分钟后再试，避免把 AT 通道刷爆 */
          if (!qosCmd) { atDead = Date.now(); }
          renderCaps();
          return;
        }
        var res = parseQos(text);
        if (res.qci !== null || res.dl || res.ul) {
          qosCmd = cmd; atDead = 0;
          if (res.qci !== null) { set('hm_qci', res.qci); }
          if (res.dl) { var c1 = fmtCap(res.dl); if (c1) { capDl = c1; } }
          if (res.ul) { var c2 = fmtCap(res.ul); if (c2) { capUl = c2; } }
          renderCaps();
          if (res.qci === null || (!res.dl && !res.ul)) { step(); }
          return;
        }
        step();
      });
    }
    step();
  }
  function pollSignalExtra() {
    if (document.hidden || !E('hm_rsrp') || !bridge.state().ready) { return; }
    bridge.get('lte_rsrp', function (ok, text) {
      var m = ok ? /(-?\d{2,3})/.exec(String(text)) : null;
      var v = m ? m[1] : '';
      var el = E('hm_rsrp');
      if (el) { el.textContent = v ? (v + ' dBm') : '--'; }
    });
  }

  /* ---------- 详细信息折叠 ---------- */
  function bindMore() {
    var a = E('hm_more'), box = E('hm_more_box');
    if (!a || !box || a.getAttribute('data-bound') === '1') { return; }
    a.setAttribute('data-bound', '1');
    a.onclick = function () {
      var on = box.className.indexOf('open') >= 0;
      box.className = on ? 'hm-more-box' : 'hm-more-box open';
      a.className = on ? 'hm-more' : 'hm-more open';
    };
  }

  /* ---------- 生命周期 ---------- */
  var infoTick = 0;
  function ensure() {
    var present = !!E('hm_sim_card');
    if (!present) {
      if (timerCore) {
        clearInterval(timerCore); clearInterval(timerInfo); clearInterval(timerAt); clearInterval(timerReconnect);
        timerCore = timerInfo = timerAt = timerReconnect = null;
      }
      return;
    }
    bindMore();
    if (!timerCore) {
      /* 页面是重新注入的（DOM 全新，元素都是 --），清掉跨页缓存以便重新渲染 */
      lastBand = ''; atDead = 0;
      timerCore = setInterval(function () {
        if (document.hidden || !E('hm_sim_card')) { return; }
        poll(CORE, function (d) { if (d) { renderCore(d); } renderSimHint(); });
        infoTick++;
        if (infoTick % 5 === 0) { poll(INFO, function (d) { if (d) { renderInfo(d); } }); }
      }, 3000);
      timerInfo = setInterval(pollBand, 12000);
      timerAt = setInterval(pollQos, 60000);
      timerReconnect = setInterval(function () {
        if (!document.hidden && !bridge.state().ready) { bridge.connect(function () {}); }
      }, 30000);
      poll(CORE, function (d) { if (d) { renderCore(d); renderSimHint(); } });
      poll(INFO, function (d) { if (d) { renderInfo(d); } });
      bridge.connect(function (ok) {
        if (ok) { pollBand(); pollQos(); pollSignalExtra(); }
      });
      setTimeout(function () { bridge.get('wifi_mac', function (ok, t) {
        var m = ok ? /([0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5})/.exec(String(t)) : null;
        if (m) { set('hm_wifimac', m[1]); }
      }); }, 1500);
    }
  }


/* ---------- 顶栏文字中文化（不管插哪家卡都显示中文） ---------- */
  var NET_CN = [[/nr|5g/i, '5G'], [/lte|fdd|tdd|4g/i, '4G'], [/hspa|hsdpa|umts|wcdma|3g/i, '3G'],
                [/edge|gprs|gsm|2g/i, '2G'], [/limited/i, '受限服务'], [/no.?service/i, '无服务']];
  var OPER_CN = [[/unicom|cucc|\u8054\u901a|46001|46006/i, '\u4e2d\u56fd\u8054\u901a'],
                 [/mobile|cmcc|\u79fb\u52a8|46000|46002|46004|46007|46008/i, '\u4e2d\u56fd\u79fb\u52a8'],
                 [/telecom|ctcc|\u7535\u4fe1|46003|46005|46011|46012/i, '\u4e2d\u56fd\u7535\u4fe1'],
                 [/broadnet|cbn|\u5e7f\u7535|46015/i, '\u4e2d\u56fd\u5e7f\u7535']];
  function mapCn(t, table) {
    for (var i = 0; i < table.length; i++) { if (table[i][0].test(t)) { return table[i][1]; } }
    return t;
  }
  function cnTopBar() {
    var a = document.getElementById('networkType');
    if (a) {
      var t = (a.textContent || '').trim();
      if (t && !/^\d+G$|\u9650\u5236|\u65e0\u670d\u52a1/.test(t)) {
        var v = mapCn(t, NET_CN);
        if (v !== t) { a.textContent = v; }
      }
    }
    var b = document.getElementById('operator');
    if (b) {
      var u = (b.textContent || '').trim();
      if (u && !/^\u4e2d\u56fd/.test(u)) {
        var w = mapCn(u, OPER_CN);
        if (w !== u) { b.textContent = w; }
      }
    }
  }
  function watchTopBar() {
    cnTopBar();
    try {
      var ob = new MutationObserver(function () { cnTopBar(); });
      ['networkType', 'operator'].forEach(function (id) {
        var el = document.getElementById(id);
        if (el && !el.getAttribute('data-cnwatch')) { el.setAttribute('data-cnwatch', '1'); ob.observe(el, { childList: true, characterData: true, subtree: true }); }
      });
    } catch (e) { }
  }
  setInterval(watchTopBar, 1000);

  return {
    init: function () {
      setInterval(ensure, 1200);
      setTimeout(ensure, 300);
    }
  };
});
