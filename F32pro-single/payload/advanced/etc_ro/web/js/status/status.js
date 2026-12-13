define([], function () {
  function E(id){ return document.getElementById(id); }
  function pct(id,bar,v){ var e=E(id); if(e){ e.textContent=(v===undefined||v===null)?'--':v+'%'; } var b=E(bar); if(b){ b.style.width=((v||0)>100?100:(v||0))+'%'; } }
  function set(id,v){ var e=E(id); if(e){ e.textContent=(v===undefined||v===null||v==='')?'--':v; } }
  /* seconds -> human readable: 59 秒 / 12 分 5 秒 / 2 小时 5 分 / 3 天 4 小时 */
  function fmtUp(s){
    s = parseInt(s, 10);
    if (isNaN(s) || s < 0) { return ''; }
    if (s < 60) { return s + ' 秒'; }
    var m = Math.floor(s / 60);
    if (m < 60) { return m + ' 分 ' + (s % 60) + ' 秒'; }
    var h = Math.floor(m / 60);
    if (h < 24) { return h + ' 小时 ' + (m % 60) + ' 分'; }
    var d = Math.floor(h / 24);
    return d + ' 天 ' + (h % 24) + ' 小时';
  }
  /* kB -> KB / MB / GB */
  function fmtKB(kb){
    kb = parseFloat(kb);
    if (isNaN(kb) || kb < 0) { return ''; }
    if (kb < 1024) { return Math.round(kb) + ' KB'; }
    var mb = kb / 1024;
    if (mb < 1024) { return mb.toFixed(mb < 10 ? 1 : 0) + ' MB'; }
    return (mb / 1024).toFixed(2) + ' GB';
  }
  /* "43.18 40.83 26.20" -> "1 分 43.18 · 5 分 40.83 · 15 分 26.20" */
  function fmtLoad(s){
    var a = String(s === undefined || s === null ? '' : s).trim().split(/\s+/).filter(function (x) { return x !== ''; });
    if (!a.length) { return ''; }
    var lb = ['1 分', '5 分', '15 分'], out = [];
    for (var i = 0; i < a.length && i < 3; i++) {
      var v = parseFloat(a[i]);
      /* v3.2: 该内核按 100 倍刻度上报负载（单核空载显示 44 实为 0.44），>=20 自动换算 */
      if (!isNaN(v) && v >= 20) { v = v / 100; }
      out.push(lb[i] + ' ' + (isNaN(v) ? a[i] : v.toFixed(2)));
    }
    return out.join(' · ');
  }
  /* "16%  1920/12284 kB" -> "1.9 MB / 12.0 MB（16%）" */
  function fmtSwap(s){
    var t = String(s === undefined || s === null ? '' : s);
    if (!t.replace(/\s/g, '')) { return ''; }
    var m = /(\d+)\s*\/\s*(\d+)/.exec(t);
    var p = /(\d+(?:\.\d+)?)\s*%/.exec(t);
    var used = m ? parseInt(m[1], 10) : 0, tot = m ? parseInt(m[2], 10) : 0;
    if (!tot) { return '未启用'; }
    return fmtKB(used) + ' / ' + fmtKB(tot) + (p ? ('（' + p[1] + '%）') : '');
  }
  function load(){
    try{
      var x = new XMLHttpRequest();
      x.onreadystatechange = function(){
        if (x.readyState === 4 && x.status === 200) {
          try {
            var j = JSON.parse(x.responseText);
            pct('ss_cpu', 'ss_cpu_bar', j.cpu);
            pct('ss_mem', 'ss_mem_bar', j.mem);
            set('ss_up', fmtUp(j.uptime));
            set('ss_load', fmtLoad(j.load));
            var total = parseInt(j.memtotal, 10) || 0, avail = parseInt(j.memavail, 10) || 0;
            set('ss_meminfo', total ? (fmtKB(total - avail) + ' / ' + fmtKB(total) + (typeof j.mem === 'number' ? ('（' + j.mem + '%）') : '')) : '');
            set('ss_swap', fmtSwap(j.swap));
          } catch (e) {}
        }
      };
      x.open('GET', '/sysstat.json?_=' + new Date().getTime(), true);
      x.send();
    } catch (e) {}
  }
  return { init: function(){ load(); setInterval(load, 5000); } };
});
