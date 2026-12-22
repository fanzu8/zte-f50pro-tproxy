/* F50Pro ap-relay status page: chargecap-style metrics + single multi-axis chart. */
(function () {
  'use strict';

  var JSON_URL = '/cgi-bin/status.json';
  var HISTORY_KEEP = 172800;
  var MAX_POINTS = 3600;
  var WINDOW_VALUES = [15, 30, 60, 120, 300, 600, 1800, 3600, 7200, 14400, 28800, 43200, 64800, 86400, 129600, 172800];
  var SAMPLE_VALUES = [10, 30, 50, 100, 300, 500, 1000, 2000, 3000, 5000, 10000, 15000, 20000];
  var DEFAULT_WINDOW = 60;
  var DEFAULT_INTERVAL = 500;
  var STORE_NET = 'aprelay.status.net';
  var STORE_METRICS = 'aprelay.status.metrics.v3';
  var STORE_WINDOW = 'aprelay.status.window';
  var STORE_INTERVAL = 'aprelay.status.interval';
  var DEFAULT_METRICS = ['cpu_used', 'soc_c', 'mem_used'];

  var windowSecs = DEFAULT_WINDOW;
  var intervalMs = DEFAULT_INTERVAL;
  var timer = null;
  var currentData = null;
  var selectedIfaces = null;
  var lastIfaceKeys = '';
  var busy = false;
  var history = {};
  var selectedMetrics = [];

  function $(id) { return document.getElementById(id); }
  function isNum(v) { return typeof v === 'number' && isFinite(v); }
  function text(id, v) { var e = $(id); if (e) e.textContent = v; }

  function storeGet(k) {
    try { return window.localStorage.getItem(k); } catch (e) { return null; }
  }
  function storeSet(k, v) {
    try { window.localStorage.setItem(k, v); } catch (e) { /* ignore */ }
  }

  function humanBytes(bytes) {
    if (!isNum(bytes)) return '—';
    var neg = bytes < 0 ? '-' : '';
    var v = Math.abs(bytes);
    var units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
    var d = v >= 100 ? 0 : (v >= 10 ? 1 : 2);
    return neg + v.toFixed(d) + ' ' + units[i];
  }
  function fmtMB(mb) { return isNum(mb) ? humanBytes(mb * 1048576) : '—'; }
  function fmtRate(bps) { return isNum(bps) ? humanBytes(bps) + '/s' : '—'; }
  function fmtCount(v, suffix) {
    if (!isNum(v)) return '—';
    var a = Math.abs(v);
    if (a >= 1000000) return (v / 1000000).toFixed(2) + 'M' + (suffix || '');
    if (a >= 1000) return (v / 1000).toFixed(1) + 'k' + (suffix || '');
    return Math.round(v) + (suffix || '');
  }
  function fmtPps(v) { return fmtCount(v, ' pps'); }
  function fmtVolt(v) { return isNum(v) ? v.toFixed(3) + ' V' : '—'; }
  function fmtTemp(v) { return isNum(v) ? v.toFixed(1) + '°C' : '—'; }
  function fmtPct(v) { return isNum(v) ? v.toFixed(1) + '%' : '—'; }
  function fmtLoad(v) { return isNum(v) ? v.toFixed(2) : '—'; }
  function fmtInt(v) { return isNum(v) ? String(Math.round(v)) : '—'; }

  function parseCpuList(s) {
    var set = {};
    if (!s) return set;
    String(s).split(',').forEach(function (part) {
      part = part.trim();
      if (!part) return;
      if (part.indexOf('-') > 0) {
        var a = part.split('-');
        var lo = parseInt(a[0], 10), hi = parseInt(a[1], 10);
        if (!isNaN(lo) && !isNaN(hi) && hi >= lo) {
          for (var i = lo; i <= hi && i < 256; i++) set[i] = true;
        }
      } else {
        var n = parseInt(part, 10);
        if (!isNaN(n)) set[n] = true;
      }
    });
    return set;
  }

  function cpuPercent(d, name) {
    if (!d || !d.cpu || !d.cpu.percent) return null;
    var v = d.cpu.percent[name];
    return isNum(v) ? v : null;
  }
  function cpuUsedPercent(d) {
    if (!d || !d.cpu || !d.cpu.percent) return null;
    var p = d.cpu.percent;
    if (isNum(p.idle)) return Math.max(0, Math.min(100, 100 - p.idle));
    var keys = ['user', 'nice', 'system', 'iowait', 'irq', 'softirq', 'steal'];
    var sum = 0, found = false;
    keys.forEach(function (k) {
      if (isNum(p[k])) { sum += p[k]; found = true; }
    });
    return found ? sum : null;
  }
  function memCachedMB(d) {
    if (!d || !d.memory) return null;
    var m = d.memory;
    if (!isNum(m.Buffers_MB) || !isNum(m.Cached_MB) || !isNum(m.SReclaimable_MB)) return null;
    return m.Buffers_MB + m.Cached_MB + m.SReclaimable_MB;
  }
  function netAgg(d, field) {
    if (!d || !d.net || !d.net.interfaces || !selectedIfaces || !selectedIfaces.length) return null;
    var sum = 0, found = false;
    selectedIfaces.forEach(function (name) {
      var it = d.net.interfaces[name];
      if (it && isNum(it[field])) { sum += it[field]; found = true; }
    });
    return found ? sum : null;
  }

  function series(key, group, label, unit, color, side, fmt, get) {
    return { key: key, group: group, label: label, unit: unit, color: color, side: side, fmt: fmt, get: get };
  }

  var SERIES = [
    series('vbus_v', '电源', 'VBUS', 'V', '#62a0ea', 'left', 'v', function (d) { return d.power && d.power.vbus_v; }),
    series('soc_c', '温度', 'SoC', '°C', '#f5c211', 'right', 'c', function (d) { return d.thermal && d.thermal.soc_c; }),
    series('board_c', '温度', '主板', '°C', '#ff7800', 'left', 'c', function (d) { return d.thermal && d.thermal.board_c; }),
    series('gpu_c', '温度', 'GPU', '°C', '#e66100', 'right', 'c', function (d) { return d.thermal && d.thermal.gpu_c; }),
    series('cpu_used', 'CPU', 'CPU', '%', '#3b82f6', 'left', 'pct', cpuUsedPercent),
    series('cpu_user', 'CPU', '%usr', '%', '#3584e4', 'left', 'pct', function (d) { return cpuPercent(d, 'user'); }),
    series('cpu_nice', 'CPU', '%nice', '%', '#9141ac', 'right', 'pct', function (d) { return cpuPercent(d, 'nice'); }),
    series('cpu_system', 'CPU', '%sys', '%', '#c061cb', 'left', 'pct', function (d) { return cpuPercent(d, 'system'); }),
    series('cpu_idle', 'CPU', '%idle', '%', '#33d17a', 'right', 'pct', function (d) { return cpuPercent(d, 'idle'); }),
    series('cpu_iowait', 'CPU', '%iowait', '%', '#f6d32d', 'left', 'pct', function (d) { return cpuPercent(d, 'iowait'); }),
    series('cpu_irq', 'CPU', '%irq', '%', '#f66151', 'right', 'pct', function (d) { return cpuPercent(d, 'irq'); }),
    series('cpu_softirq', 'CPU', '%soft', '%', '#ff9f43', 'left', 'pct', function (d) { return cpuPercent(d, 'softirq'); }),
    series('cpu_steal', 'CPU', '%steal', '%', '#a51d2d', 'right', 'pct', function (d) { return cpuPercent(d, 'steal'); }),
    series('load1', 'CPU', 'load1', '', '#ffbe6f', 'left', 'load', function (d) { return d.cpu && d.cpu.load1; }),
    series('mem_used', '内存', 'used', 'MB', '#26a269', 'right', 'mb', function (d) { return d.memory && d.memory.used_MB; }),
    series('mem_avail', '内存', 'avail', 'MB', '#57e389', 'left', 'mb', function (d) { return d.memory && d.memory.MemAvailable_MB; }),
    series('mem_cached', '内存', 'cached', 'MB', '#8ff0a4', 'right', 'mb', function (d) { return memCachedMB(d); }),
    series('mem_swap', '内存', 'swap', 'MB', '#813d9c', 'left', 'mb', function (d) { return d.memory && d.memory.swap_used_MB; }),
    series('disk_used_pct', '存储', '/data', '%', '#e5a50a', 'right', 'pct', function (d) {
      return d.filesystem && d.filesystem['/data'] && d.filesystem['/data'].used_pct;
    }),
    series('net_rx', '网络', '↓', 'B/s', '#2ec27e', 'left', 'rate', function (d) { return netAgg(d, 'rx_bytes_per_second'); }),
    series('net_tx', '网络', '↑', 'B/s', '#62a0ea', 'right', 'rate', function (d) { return netAgg(d, 'tx_bytes_per_second'); }),
    series('net_rx_pps', '网络', '↓pps', 'pps', '#57e389', 'left', 'pps', function (d) { return netAgg(d, 'rx_packets_per_second'); }),
    series('net_tx_pps', '网络', '↑pps', 'pps', '#99c1f1', 'right', 'pps', function (d) { return netAgg(d, 'tx_packets_per_second'); }),
    series('sockets', '网络', 'sockets', '', '#c0bfbc', 'left', 'int', function (d) {
      return d.net && d.net.sockstat && d.net.sockstat.sockets;
    })
  ];
  var SERIES_BY_KEY = {};
  SERIES.forEach(function (s) { SERIES_BY_KEY[s.key] = s; });

  function loadSelectedMetrics() {
    var out = [];
    var raw = storeGet(STORE_METRICS);
    if (raw) {
      try {
        var arr = JSON.parse(raw);
        if (Array.isArray(arr)) {
          arr.forEach(function (k) { if (SERIES_BY_KEY[k] && out.indexOf(k) < 0) out.push(k); });
        }
      } catch (e) { /* ignore */ }
    }
    if (!out.length) out = DEFAULT_METRICS.slice();
    return out;
  }
  function saveSelectedMetrics() { storeSet(STORE_METRICS, JSON.stringify(selectedMetrics)); }

  function loadViewSettings() {
    var w = parseInt(storeGet(STORE_WINDOW), 10);
    if (!isNaN(w) && WINDOW_VALUES.indexOf(w) >= 0) windowSecs = w;
    var it = parseInt(storeGet(STORE_INTERVAL), 10);
    if (!isNaN(it) && SAMPLE_VALUES.indexOf(it) >= 0) intervalMs = it;
  }
  function saveViewSettings() {
    storeSet(STORE_WINDOW, String(windowSecs));
    storeSet(STORE_INTERVAL, String(intervalMs));
  }

  function buildMetricPicker() {
    var box = $('metriclist');
    if (!box) return;
    box.innerHTML = '';
    var groups = [];
    SERIES.forEach(function (s) {
      var g = null;
      groups.forEach(function (x) { if (x.name === s.group) g = x; });
      if (!g) { g = { name: s.group, items: [] }; groups.push(g); }
      g.items.push(s);
    });
    groups.forEach(function (g) {
      var wrap = document.createElement('div');
      wrap.className = 'mgroup';
      var title = document.createElement('div');
      title.className = 'mgroup-title';
      title.textContent = g.name;
      wrap.appendChild(title);
      var list = document.createElement('div');
      list.className = 'mgroup-list';
      g.items.forEach(function (s) {
        var lab = document.createElement('label');
        lab.className = 'mcheck';
        var cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.checked = selectedMetrics.indexOf(s.key) >= 0;
        cb.addEventListener('change', function () {
          var i = selectedMetrics.indexOf(s.key);
          if (cb.checked && i < 0) selectedMetrics.push(s.key);
          if (!cb.checked && i >= 0) selectedMetrics.splice(i, 1);
          saveSelectedMetrics();
          updateChartSummary();
          drawChart();
        });
        var dot = document.createElement('span');
        dot.className = 'mdot';
        dot.style.background = s.color;
        var txt = document.createElement('span');
        txt.textContent = s.label + (s.unit ? ' (' + s.unit + ')' : '');
        lab.appendChild(cb);
        lab.appendChild(dot);
        lab.appendChild(txt);
        list.appendChild(lab);
      });
      wrap.appendChild(list);
      box.appendChild(wrap);
    });
    updateChartSummary();
  }
  function updateChartSummary() {
    var e = $('chartsum');
    if (!e) return;
    e.textContent = '指标选择 (' + selectedMetrics.length + ')';
  }

  function renderCpuClusters(onlineStr) {
    var online = parseCpuList(onlineStr);
    var clusters = [
      { name: 'A55', cores: [0, 1, 2, 3, 4, 5] },
      { name: 'A78', cores: [6, 7] }
    ];
    var root = $('cpu_clusters');
    if (!root) return;
    root.innerHTML = '';
    clusters.forEach(function (c) {
      var row = document.createElement('div');
      row.className = 'cpu-cluster';
      var name = document.createElement('span');
      name.className = 'cname';
      name.textContent = c.name;
      row.appendChild(name);
      var count = 0;
      c.cores.forEach(function (n) {
        var on = !!online[n];
        if (on) count++;
        var chip = document.createElement('span');
        chip.className = 'core ' + (on ? 'on' : 'off');
        chip.textContent = String(n);
        row.appendChild(chip);
      });
      var cnt = document.createElement('span');
      cnt.className = 'cluster-count';
      cnt.textContent = count + '/' + c.cores.length;
      row.appendChild(cnt);
      root.appendChild(row);
    });
  }

  function ifaceKeys(d) {
    if (!d || !d.net || !d.net.interfaces) return [];
    return Object.keys(d.net.interfaces).sort();
  }

  function chooseIfaces(keys, defaultIface) {
    var saved = null;
    var raw = storeGet(STORE_NET);
    if (raw) {
      try {
        var arr = JSON.parse(raw);
        if (Array.isArray(arr)) saved = arr;
      } catch (e) { /* ignore */ }
    }
    var out = [];
    if (saved) {
      saved.forEach(function (k) { if (keys.indexOf(k) >= 0 && out.indexOf(k) < 0) out.push(k); });
    }
    if (!out.length) {
      if (defaultIface && keys.indexOf(defaultIface) >= 0) out = [defaultIface];
      else if (keys.length) out = [keys[0]];
    }
    selectedIfaces = out;
    saveIfaces();
    return out;
  }
  function saveIfaces() { storeSet(STORE_NET, JSON.stringify(selectedIfaces || [])); }

  function renderIfacePicker(keys) {
    var list = $('iflist');
    if (!list) return;
    list.innerHTML = '';
    keys.forEach(function (k) {
      var lab = document.createElement('label');
      var cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.value = k;
      cb.checked = selectedIfaces.indexOf(k) >= 0;
      cb.addEventListener('change', function () {
        var i = selectedIfaces.indexOf(k);
        if (cb.checked && i < 0) selectedIfaces.push(k);
        if (!cb.checked && i >= 0) selectedIfaces.splice(i, 1);
        saveIfaces();
        updateIfaceSummary();
        ['net_rx', 'net_tx', 'net_rx_pps', 'net_tx_pps'].forEach(function (key) { history[key] = []; });
        if (currentData) updateDisplay(currentData);
        drawChart();
      });
      lab.appendChild(cb);
      lab.appendChild(document.createTextNode(k));
      list.appendChild(lab);
    });
    updateIfaceSummary();
  }
  function updateIfaceSummary() {
    var e = $('ifsum');
    if (!e) return;
    e.textContent = '接口: ' + (selectedIfaces && selectedIfaces.length ? selectedIfaces.join(', ') : '未选择');
  }

  function updateDisplay(d) {
    text('vbus', fmtVolt(d.power && d.power.vbus_v));

    var th = d.thermal || {};
    text('temp_soc', fmtTemp(th.soc_c));
    text('temp_board', fmtTemp(th.board_c));
    text('temp_gpu', fmtTemp(th.gpu_c));

    renderCpuClusters(d.cpu && d.cpu.online);
    text('cpu_user', fmtPct(cpuPercent(d, 'user')));
    text('cpu_nice', fmtPct(cpuPercent(d, 'nice')));
    text('cpu_system', fmtPct(cpuPercent(d, 'system')));
    text('cpu_idle', fmtPct(cpuPercent(d, 'idle')));
    text('cpu_iowait', fmtPct(cpuPercent(d, 'iowait')));
    text('cpu_irq', fmtPct(cpuPercent(d, 'irq')));
    text('cpu_softirq', fmtPct(cpuPercent(d, 'softirq')));
    text('cpu_steal', fmtPct(cpuPercent(d, 'steal')));
    text('load1', fmtLoad(d.cpu && d.cpu.load1));

    var m = d.memory || {};
    var cached = memCachedMB(d);
    text('mem_used_pct', fmtPct(m.used_pct));
    text('mem_used', fmtMB(m.used_MB));
    text('mem_total', fmtMB(m.MemTotal_MB));
    text('mem_avail', fmtMB(m.MemAvailable_MB));
    text('mem_cached', fmtMB(cached));
    text('mem_swap', fmtMB(m.swap_used_MB));

    var fs = (d.filesystem && d.filesystem['/data']) || {};
    text('disk_used', fmtMB(fs.used_MB));
    text('disk_total', fmtMB(fs.size_MB));
    text('disk_used_pct', fmtPct(fs.used_pct));

    var keys = ifaceKeys(d);
    var defaultIf = d.net && d.net.default_interface;
    var keyStr = keys.join(',');
    if (keyStr !== lastIfaceKeys) {
      lastIfaceKeys = keyStr;
      if (!selectedIfaces) chooseIfaces(keys, defaultIf);
      else {
        selectedIfaces = selectedIfaces.filter(function (k) { return keys.indexOf(k) >= 0; });
        if (!selectedIfaces.length) chooseIfaces(keys, defaultIf);
      }
      renderIfacePicker(keys);
    }
    text('net_tx', fmtRate(netAgg(d, 'tx_bytes_per_second')));
    text('net_rx', fmtRate(netAgg(d, 'rx_bytes_per_second')));
    text('net_tx_pps', fmtPps(netAgg(d, 'tx_packets_per_second')));
    text('net_rx_pps', fmtPps(netAgg(d, 'rx_packets_per_second')));
    text('net_sockets', fmtInt(d.net && d.net.sockstat && d.net.sockstat.sockets));
  }

  function recordHistory(d) {
    var now = Date.now() / 1000;
    SERIES.forEach(function (s) {
      var v = s.get(d);
      if (!isNum(v)) return;
      var arr = history[s.key] || (history[s.key] = []);
      arr.push({ t: now, v: v });
      var cut = now - HISTORY_KEEP;
      while (arr.length && arr[0].t < cut) arr.shift();
      if (arr.length > MAX_POINTS) {
        var next = [];
        for (var i = 0; i < arr.length; i += 2) next.push(arr[i]);
        var last = arr[arr.length - 1];
        if (next[next.length - 1] !== last) next.push(last);
        history[s.key] = next;
      }
    });
  }

  function fmtSpan(secs) {
    if (secs < 60) return (Math.round(secs * 10) / 10) + 's';
    if (secs >= 3600) {
      var h = secs / 3600;
      return (h === Math.round(h) ? String(h) : h.toFixed(1)) + 'h';
    }
    var m = secs / 60;
    return (m === Math.round(m) ? String(m) : m.toFixed(1)) + 'min';
  }

  function axisUnit(a) {
    if (a.s.fmt === 'rate') {
      var maxRate = Math.max(Math.abs(a.lo), Math.abs(a.hi));
      if (maxRate >= 1048576) return { unit: 'MB/s', div: 1048576 };
      if (maxRate >= 1024) return { unit: 'KB/s', div: 1024 };
      return { unit: 'B/s', div: 1 };
    }
    if (a.s.fmt === 'pps') {
      var maxPps = Math.max(Math.abs(a.lo), Math.abs(a.hi));
      if (maxPps >= 1000000) return { unit: 'Mpps', div: 1000000 };
      if (maxPps >= 1000) return { unit: 'kpps', div: 1000 };
      return { unit: 'pps', div: 1 };
    }
    return { unit: a.s.unit || '', div: 1 };
  }

  function fmtAxis(a, v) {
    var spec = axisUnit(a);
    switch (a.s.fmt) {
      case 'v': return v.toFixed(3);
      case 'c': return v.toFixed(1);
      case 'pct': return v.toFixed(0);
      case 'mb': return v.toFixed(0);
      case 'rate': return (v / spec.div).toFixed(spec.div === 1 ? 0 : 1);
      case 'pps': return (v / spec.div).toFixed(spec.div === 1 ? 0 : 1);
      case 'load': return v.toFixed(2);
      case 'int': return String(Math.round(v));
      default: return String(v);
    }
  }

  function drawChart() {
    var canvas = $('chart');
    if (!canvas) return;
    var w = canvas.clientWidth || 400;
    var h = canvas.clientHeight || 170;
    var dpr = window.devicePixelRatio || 1;
    var pw = Math.round(w * dpr), ph = Math.round(h * dpr);
    if (canvas.width !== pw || canvas.height !== ph) { canvas.width = pw; canvas.height = ph; }
    var ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    var now = Date.now() / 1000;
    var chosen = [];
    SERIES.forEach(function (s) {
      if (selectedMetrics.indexOf(s.key) < 0) return;
      var arr = (history[s.key] || []).filter(function (p) { return p.t >= now - windowSecs; });
      if (!arr.length) return;
      var lo = Infinity, hi = -Infinity;
      arr.forEach(function (p) { if (p.v < lo) lo = p.v; if (p.v > hi) hi = p.v; });
      if (lo === hi) {
        if (lo === 0) { lo = -1; hi = 1; }
        else { var p0 = Math.abs(lo) * 0.1 || 1; lo -= p0; hi += p0; }
      } else {
        var pd = (hi - lo) * 0.1;
        lo -= pd; hi += pd;
      }
      chosen.push({ s: s, pts: arr, lo: lo, hi: hi });
    });

    var axisFont = '9px -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
    var axisLineH = 11;
    ctx.font = axisFont;
    ctx.textBaseline = 'middle';

    if (!chosen.length) {
      ctx.fillStyle = '#94a3b8';
      ctx.textAlign = 'center';
      ctx.fillText('等待采样，选择上方指标以显示曲线', w / 2, h / 2);
      return;
    }

    function ticks(a) {
      return [a.hi, a.lo + (a.hi - a.lo) / 2, a.lo];
    }
    function colWidth(a) {
      var spec = axisUnit(a);
      var mw = Math.max(ctx.measureText(a.s.label).width,
                        ctx.measureText(spec.unit).width);
      ticks(a).forEach(function (v) { mw = Math.max(mw, ctx.measureText(fmtAxis(a, v)).width); });
      return Math.ceil(mw) + 4;
    }

    var left = chosen.filter(function (a) { return a.s.side === 'left'; });
    var right = chosen.filter(function (a) { return a.s.side !== 'left'; });
    var leftW = 0, rightW = 0;
    left.forEach(function (a) { leftW += colWidth(a); });
    right.forEach(function (a) { rightW += colWidth(a); });
    var padTop = 28, padBottom = 16;
    var plotL = leftW + 2;
    var plotR = w - rightW - 2;
    if (plotR - plotL < 40) {
      plotL = Math.min(w * 0.35, leftW + 2);
      plotR = Math.max(w * 0.65, w - rightW - 2);
    }
    var plotW = Math.max(30, plotR - plotL);
    var plotH = Math.max(30, h - padTop - padBottom);

    ctx.strokeStyle = '#ffffff33';
    ctx.lineWidth = 1;
    ctx.strokeRect(plotL + 0.5, padTop + 0.5, plotW, plotH);

    ctx.strokeStyle = 'rgba(148,163,184,0.14)';
    for (var i = 1; i < 4; i++) {
      var gx = plotL + plotW * i / 4;
      ctx.beginPath(); ctx.moveTo(gx, padTop); ctx.lineTo(gx, padTop + plotH); ctx.stroke();
      var gy = padTop + plotH * i / 4;
      ctx.beginPath(); ctx.moveTo(plotL, gy); ctx.lineTo(plotL + plotW, gy); ctx.stroke();
    }

    function drawAxis(a, x, alignRight) {
      var cw = colWidth(a);
      var tx = alignRight ? x + cw - 2 : x + 2;
      var spec = axisUnit(a);
      ctx.fillStyle = a.s.color;
      ctx.textAlign = alignRight ? 'right' : 'left';
      ctx.textBaseline = 'top';
      ctx.fillText(a.s.label, tx, 1);
      if (spec.unit) ctx.fillText(spec.unit, tx, 1 + axisLineH);
      ctx.textBaseline = 'middle';
      var tv = ticks(a);
      ctx.fillText(fmtAxis(a, tv[0]), tx, padTop + 2);
      ctx.fillText(fmtAxis(a, tv[1]), tx, padTop + plotH / 2);
      ctx.fillText(fmtAxis(a, tv[2]), tx, padTop + plotH - 2);
    }
    var x = 0;
    left.forEach(function (a) { drawAxis(a, x, true); x += colWidth(a); });
    x = plotR + 4;
    right.forEach(function (a) { drawAxis(a, x, false); x += colWidth(a); });

    var cut = now - windowSecs;
    chosen.forEach(function (a) {
      ctx.beginPath();
      var started = false;
      var lastX = plotL, lastY = padTop + plotH / 2;
      a.pts.forEach(function (p) {
        var px = plotL + (p.t - cut) / windowSecs * plotW;
        if (px < plotL) px = plotL;
        if (px > plotL + plotW) px = plotL + plotW;
        var py = padTop + plotH - ((p.v - a.lo) / (a.hi - a.lo)) * plotH;
        if (!started) { ctx.moveTo(px, py); started = true; } else { ctx.lineTo(px, py); }
        lastX = px; lastY = py;
      });
      ctx.strokeStyle = a.s.color;
      ctx.lineWidth = 0.75;
      ctx.lineJoin = 'round';
      ctx.lineCap = 'round';
      ctx.stroke();
      ctx.fillStyle = a.s.color;
      ctx.beginPath();
      ctx.arc(lastX, lastY, 1.6, 0, Math.PI * 2);
      ctx.fill();
    });

    ctx.fillStyle = '#94a3b8';
    ctx.font = axisFont;
    ctx.textBaseline = 'top';
    ctx.textAlign = 'left';
    ctx.fillText('-' + fmtSpan(windowSecs), plotL, padTop + plotH + 4);
    ctx.textAlign = 'center';
    ctx.fillText('-' + fmtSpan(windowSecs / 2), plotL + plotW / 2, padTop + plotH + 4);
    ctx.textAlign = 'right';
    ctx.fillText('now', plotL + plotW, padTop + plotH + 4);
  }

  function showErr(msg) {
    var e = $('errbox');
    if (!e) return;
    e.innerHTML = '';
    if (!msg) { e.className = ''; return; }
    e.className = 'err';
    e.appendChild(document.createTextNode(msg));
    var b = document.createElement('button');
    b.type = 'button';
    b.className = 'x';
    b.textContent = '×';
    b.onclick = function () { showErr(''); };
    e.appendChild(b);
  }

  function refresh() {
    if (busy || document.hidden) return;
    busy = true;
    fetch(JSON_URL, { cache: 'no-store', credentials: 'same-origin' }).then(function (r) {
      if (r.status === 401) {
        window.location.replace('/login/');
        throw new Error('未登录');
      }
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.json();
    }).then(function (d) {
      busy = false;
      currentData = d;
      showErr('');
      updateDisplay(d);
      recordHistory(d);
      drawChart();
    }).catch(function (err) {
      busy = false;
      showErr('状态读取失败：' + (err && err.message ? err.message : '请求失败'));
      drawChart();
    });
  }

  function stopTimer() {
    if (timer !== null) { window.clearInterval(timer); timer = null; }
  }
  function startTimer() {
    stopTimer();
    if (document.hidden) return;
    timer = window.setInterval(refresh, intervalMs);
  }

  function windowLabel(secs) {
    if (secs < 60) return secs + 's';
    if (secs < 3600) return (secs / 60) + 'min';
    return (secs / 3600) + 'h';
  }
  function sampleLabel(ms) { return (ms / 1000) + 's'; }
  function fillSelect(el, values, labelFn, current) {
    el.innerHTML = '';
    values.forEach(function (v) {
      var opt = document.createElement('option');
      opt.value = String(v);
      opt.textContent = labelFn(v);
      if (v === current) opt.selected = true;
      el.appendChild(opt);
    });
  }
  function initControls() {
    var winSel = $('chart_window');
    var intSel = $('chart_interval');
    if (winSel) {
      fillSelect(winSel, WINDOW_VALUES, windowLabel, windowSecs);
      winSel.value = String(windowSecs);
      if (winSel.value !== String(windowSecs)) {
        windowSecs = DEFAULT_WINDOW;
        winSel.value = String(windowSecs);
      }
      winSel.addEventListener('change', function () {
        var v = parseInt(winSel.value, 10);
        if (!isNaN(v) && WINDOW_VALUES.indexOf(v) >= 0) {
          windowSecs = v;
          saveViewSettings();
          drawChart();
        }
      });
    }
    if (intSel) {
      fillSelect(intSel, SAMPLE_VALUES, sampleLabel, intervalMs);
      intSel.value = String(intervalMs);
      if (intSel.value !== String(intervalMs)) {
        intervalMs = DEFAULT_INTERVAL;
        intSel.value = String(intervalMs);
      }
      intSel.addEventListener('change', function () {
        var v = parseInt(intSel.value, 10);
        if (!isNaN(v) && SAMPLE_VALUES.indexOf(v) >= 0) {
          intervalMs = v;
          saveViewSettings();
          startTimer();
        }
      });
    }
  }

  function init() {
    loadViewSettings();
    selectedMetrics = loadSelectedMetrics();
    buildMetricPicker();
    initControls();
    window.addEventListener('resize', drawChart);
    window.addEventListener('pagehide', stopTimer);
    window.addEventListener('beforeunload', stopTimer);
    document.addEventListener('visibilitychange', function () {
      if (document.hidden) {
        stopTimer();
      } else {
        refresh();
        startTimer();
      }
    });
    refresh();
    startTimer();
    drawChart();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
