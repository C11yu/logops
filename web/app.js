/* LogOps 看板 —— 原生 JS，零依赖，无 CDN
 * 数据契约（接口约定 v2.2 第 5 节）：
 *   固定三列 metric,dimension,value
 *   metric ∈ total_requests / unique_ips / top_url / status_code / error_5xx / hourly
 *   hourly 固定 24 行，dimension 为 "00".."23"，北京时间（UTC+8）
 */
(function () {
  'use strict';

  var SOURCES = {
    sim:  { path: 'data/summary.csv',      label: '模拟日志 access.log' },
    real: { path: 'data/real/summary.csv', label: '真实日志 nginx_access.log' }
  };
  var HOURLY_ROWS = 24;

  // ---------- 元素 ----------
  var elKpis    = document.getElementById('kpis');
  var elNote    = document.getElementById('panel-note');
  var elNoteTxt = document.getElementById('note-text');
  var elTop     = document.querySelector('#topn tbody');
  var elTopHint = document.getElementById('topn-hint');
  var elStatus  = document.querySelector('#status tbody');
  var elGroups  = document.getElementById('status-groups');
  var elStatusHint = document.getElementById('status-hint');
  var elHourly  = document.getElementById('hourly');
  var elHourlyHint = document.getElementById('hourly-hint');
  var elErr     = document.querySelector('#err5xx tbody');
  var elChecks  = document.querySelector('#checks tbody');
  var elUpdated = document.getElementById('updated');
  var elSrcPath = document.getElementById('src-path');
  var elSource  = document.getElementById('source');

  // ---------- 工具 ----------
  function esc(s) {
    return String(s === null || s === undefined ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  function toNum(v) {
    if (v === undefined || v === null) return null;
    var s = String(v).trim();
    if (s === '' || !/^-?\d+(\.\d+)?$/.test(s)) return null;
    var n = Number(s);
    return isFinite(n) ? n : null;
  }

  function fmt(n) {
    if (n === null || n === undefined) return '—';
    return n.toLocaleString('zh-CN');
  }

  function pct(a, b) {
    if (!b) return null;
    return (a / b) * 100;
  }

  function pad2(s) {
    var t = String(s).trim();
    if (!/^\d+$/.test(t)) return null;
    var n = Number(t);
    if (n < 0 || n > 23) return null;
    return (n < 10 ? '0' : '') + n;
  }

  /* 完整 CSV 解析：支持引号包裹、字段内逗号、"" 转义、CRLF。
   * 契约要求前端不得用 split(',') 解析整行。 */
  function parseCSV(text) {
    var rows = [], row = [], cur = '', inQuote = false, i, ch;
    for (i = 0; i < text.length; i++) {
      ch = text.charAt(i);
      if (inQuote) {
        if (ch === '"') {
          if (text.charAt(i + 1) === '"') { cur += '"'; i++; }
          else { inQuote = false; }
        } else { cur += ch; }
      } else if (ch === '"') {
        inQuote = true;
      } else if (ch === ',') {
        row.push(cur); cur = '';
      } else if (ch === '\n') {
        row.push(cur); rows.push(row); row = []; cur = '';
      } else if (ch === '\r') {
        /* 忽略 */
      } else {
        cur += ch;
      }
    }
    if (cur !== '' || row.length) { row.push(cur); rows.push(row); }
    return rows.filter(function (r) {
      return r.some(function (c) { return String(c).trim() !== ''; });
    });
  }

  function toObjects(rows) {
    if (!rows.length) return { header: [], items: [] };
    var head = rows[0].map(function (h) { return String(h).trim().toLowerCase(); });
    var items = rows.slice(1).map(function (r) {
      var o = {};
      head.forEach(function (h, idx) {
        o[h] = (r[idx] === undefined ? '' : String(r[idx]).trim());
      });
      return o;
    });
    return { header: head, items: items };
  }

  // ---------- 建模：把长表按 metric 归位 ----------
  function buildModel(items) {
    var m = {
      total: null,
      unique: null,
      top: [],
      status: [],
      err5: [],
      hourly: [],
      unknownMetrics: []
    };
    var hourMap = {};

    items.forEach(function (o) {
      var metric = (o.metric || '').toLowerCase();
      var dim = o.dimension || '';
      var val = toNum(o.value);

      if (metric === 'total_requests') { m.total = (m.total || 0) + (val || 0); return; }
      if (metric === 'unique_ips')     { m.unique = (m.unique || 0) + (val || 0); return; }
      if (metric === 'top_url')        { if (val !== null) m.top.push({ dim: dim, val: val }); return; }
      if (metric === 'status_code')    { if (val !== null) m.status.push({ dim: dim, val: val }); return; }
      if (metric === 'error_5xx')      { if (val !== null) m.err5.push({ dim: dim, val: val }); return; }
      if (metric === 'hourly') {
        var h = pad2(dim);
        if (h !== null && val !== null) hourMap[h] = (hourMap[h] || 0) + val;
        return;
      }
      if (metric) m.unknownMetrics.push(metric);
    });

    // hourly 补齐 24 行，缺的填 0
    for (var i = 0; i < HOURLY_ROWS; i++) {
      var k = (i < 10 ? '0' : '') + i;
      m.hourly.push({ dim: k, val: hourMap[k] || 0 });
    }

    m.top.sort(function (a, b) {
      return b.val - a.val || a.dim.localeCompare(b.dim);
    });
    m.status.sort(function (a, b) { return Number(a.dim) - Number(b.dim); });
    m.err5.sort(function (a, b) { return Number(a.dim) - Number(b.dim); });
    return m;
  }

  function sumOf(list) {
    return list.reduce(function (a, x) { return a + x.val; }, 0);
  }

  // ---------- 渲染 ----------
  function kpi(label, value, unit, level) {
    return '<div class="kpi' + (level ? ' is-' + level : '') + '">' +
           '<div class="label">' + esc(label) + '</div>' +
           '<div class="value">' + value + (unit ? '<span class="unit">' + esc(unit) + '</span>' : '') + '</div>' +
           '</div>';
  }

  function renderKpis(m) {
    var total = m.total;
    var fiveSum = sumOf(m.err5);
    var fiveRate = total ? pct(fiveSum, total) : null;
    var peak = m.hourly.reduce(function (a, b) { return b.val > a.val ? b : a; }, m.hourly[0]);
    var top1 = m.top.length ? m.top[0] : null;
    var parts = [];

    parts.push(kpi('总请求数', fmt(total), '条'));
    parts.push(kpi('独立 IP', fmt(m.unique), '个'));
    parts.push(kpi('5xx 请求', fmt(fiveSum), '条', fiveRate >= 5 ? 'bad' : (fiveRate >= 1 ? 'warn' : 'ok')));
    parts.push(kpi('5xx 占比', fiveRate === null ? '—' : fiveRate.toFixed(2), '%',
                   fiveRate !== null && fiveRate >= 5 ? 'bad' : (fiveRate !== null && fiveRate >= 1 ? 'warn' : 'ok')));
    parts.push(kpi('峰值时段', peak && peak.val ? peak.dim + ':00' : '—', '', ''));
    var top1Text = '—';
    if (top1) top1Text = top1.dim.length > 20 ? top1.dim.slice(0, 19) + '…' : top1.dim;
    parts.push(kpi('TOP1 路径', esc(top1Text), '', 'text'));
    elKpis.innerHTML = parts.join('');
  }

  function statusClass(code) {
    var c = Number(code);
    if (c >= 500) return 'p5';
    if (c >= 400) return 'p4';
    if (c >= 300) return 'p3';
    if (c >= 200) return 'p2';
    return '';
  }

  function renderGroups(m) {
    var buckets = { '2xx': 0, '3xx': 0, '4xx': 0, '5xx': 0 }, other = 0;
    m.status.forEach(function (s) {
      var c = Number(s.dim);
      if (c >= 200 && c < 300) buckets['2xx'] += s.val;
      else if (c >= 300 && c < 400) buckets['3xx'] += s.val;
      else if (c >= 400 && c < 500) buckets['4xx'] += s.val;
      else if (c >= 500 && c < 600) buckets['5xx'] += s.val;
      else other += s.val;
    });
    var total = sumOf(m.status) || m.total || 0;
    var html = ['2xx', '3xx', '4xx', '5xx'].map(function (k) {
      var share = pct(buckets[k], total);
      return '<div class="grp ' + (k === '5xx' ? 'p5' : '') + '">' +
             '<div class="k">' + k + '</div>' +
             '<div class="v">' + fmt(buckets[k]) + '</div>' +
             '<div class="k">' + (share === null ? '—' : share.toFixed(1) + '%') + '</div></div>';
    });
    if (other) {
      html.push('<div class="grp"><div class="k">其它</div><div class="v">' + fmt(other) + '</div></div>');
    }
    elGroups.innerHTML = html.join('');
    elStatusHint.textContent = '共 ' + m.status.length + ' 个状态码';
  }

  function renderTop(m) {
    if (!m.top.length) {
      elTop.innerHTML = '<tr><td colspan="4" class="empty">CSV 中没有 top_url 记录</td></tr>';
      elTopHint.textContent = '';
      return;
    }
    var base = m.total || sumOf(m.status) || 0;
    var html = m.top.map(function (p, i) {
      var share = pct(p.val, base);
      return '<tr><td class="num w-idx">' + (i + 1) + '</td>' +
             '<td class="path">' + esc(p.dim) + '</td>' +
             '<td class="num">' + fmt(p.val) + '</td>' +
             '<td class="num">' + (share === null ? '—' : share.toFixed(2) + '%') + '</td></tr>';
    });
    elTop.innerHTML = html.join('');
    elTopHint.textContent = m.top.length + ' 条（已按 TOP_N 截取，降序）';
  }

  function renderStatus(m) {
    if (!m.status.length) {
      elStatus.innerHTML = '<tr><td colspan="4" class="empty">CSV 中没有 status_code 记录</td></tr>';
      return;
    }
    var total = sumOf(m.status) || m.total || 0;
    var html = m.status.map(function (s) {
      var share = pct(s.val, total);
      var cls = statusClass(s.dim);
      return '<tr><td class="num">' + esc(s.dim) + '</td>' +
             '<td><span class="pill ' + cls + '">' + (cls ? cls.slice(1) + 'xx' : '—') + '</span></td>' +
             '<td class="num">' + fmt(s.val) + '</td>' +
             '<td class="num">' + (share === null ? '—' : share.toFixed(2) + '%') + '</td></tr>';
    });
    elStatus.innerHTML = html.join('');
  }

  function renderHourly(m) {
    var list = m.hourly;
    var max = list.reduce(function (a, b) { return b.val > a ? b.val : a; }, 0);
    if (!max) {
      elHourly.innerHTML = '<div class="empty">24 个时段均为 0，请检查 hourly 记录</div>';
      elHourlyHint.textContent = '';
      return;
    }
    var peak = list.reduce(function (a, b) { return b.val >= a.val ? b : a; }, list[0]);
    var cols = list.map(function (h) {
      var hpct = max ? Math.max(2, (h.val / max) * 100) : 2;
      var cls = h.val === 0 ? ' is-zero' : (h.dim === peak.dim && h.val === peak.val ? ' is-peak' : '');
      return '<div class="hour-col" title="' + esc(h.dim) + ':00 = ' + fmt(h.val) + '">' +
             '<div class="hour-val">' + (h.val ? fmt(h.val) : '') + '</div>' +
             '<div class="hour-fill' + cls + '" style="height:' + hpct.toFixed(1) + '%"></div>' +
             '</div>';
    }).join('');
    var axis = list.map(function (h) { return '<span>' + esc(h.dim) + '</span>'; }).join('');
    elHourly.innerHTML = '<div class="chart">' + cols + '</div>' +
                         '<div class="hour-axis">' + axis + '</div>';
    elHourlyHint.innerHTML = '峰值时段 <b>' + esc(peak.dim) + ':00–' + esc(peak.dim) + ':59</b>，' +
                             '共 <b>' + fmt(peak.val) + '</b> 次；标签为北京时间整点';
  }

  function renderErr5(m) {
    if (!m.err5.length) {
      elErr.innerHTML = '<tr><td colspan="3" class="empty">无 5xx 记录</td></tr>';
      return;
    }
    var total = sumOf(m.err5) || 0;
    var html = m.err5.map(function (s) {
      var share = pct(s.val, total);
      return '<tr><td class="num">' + esc(s.dim) + '</td>' +
             '<td class="num">' + fmt(s.val) + '</td>' +
             '<td class="num">' + (share === null ? '—' : share.toFixed(1) + '%') + '</td></tr>';
    });
    elErr.innerHTML = html.join('');
  }

  function checkRow(name, left, right, ok) {
    return '<tr><td>' + esc(name) + '</td>' +
           '<td class="num">' + fmt(left) + '</td>' +
           '<td class="num">' + fmt(right) + '</td>' +
           '<td><span class="badge ' + (ok ? 'ok' : 'ng') + '">' + (ok ? '通过' : '不一致') + '</span></td></tr>';
  }

  function renderChecks(m) {
    var statusSum = sumOf(m.status);
    var hourlySum = sumOf(m.hourly);
    var errSum = sumOf(m.err5);
    var s5 = m.status.filter(function (s) {
      var c = Number(s.dim);
      return c >= 500 && c < 600;
    }).reduce(function (a, s) { return a + s.val; }, 0);
    var total = m.total === null ? statusSum : m.total;

    var rows = [];
    rows.push(checkRow('sum(status_code) = total_requests', statusSum, total, statusSum === total));
    rows.push(checkRow('sum(hourly) = total_requests', hourlySum, total, hourlySum === total));
    rows.push(checkRow('sum(error_5xx) = 5xx 状态码合计', errSum, s5, errSum === s5));

    var extra = [];
    if (m.top.length) {
      extra.push(checkRow('TOP N 计数 ≤ 总请求数', m.top[0].val, total, m.top[0].val <= total));
    }
    if (m.unique !== null) {
      extra.push(checkRow('unique_ips ≤ 总请求数', m.unique, total, m.unique <= total));
    }
    elChecks.innerHTML = rows.concat(extra).join('');
  }

  function showNote(html) {
    if (!html) { elNote.hidden = true; elNoteTxt.innerHTML = ''; return; }
    elNote.hidden = false;
    elNoteTxt.innerHTML = html;
  }

  function clearAll(message) {
    elKpis.innerHTML = '';
    elTop.innerHTML = '<tr><td colspan="4" class="empty">' + esc(message) + '</td></tr>';
    elStatus.innerHTML = '<tr><td colspan="4" class="empty">' + esc(message) + '</td></tr>';
    elErr.innerHTML = '<tr><td colspan="3" class="empty">' + esc(message) + '</td></tr>';
    elChecks.innerHTML = '<tr><td colspan="4" class="empty">' + esc(message) + '</td></tr>';
    elHourly.innerHTML = '<div class="empty">' + esc(message) + '</div>';
    elGroups.innerHTML = '';
  }

  // ---------- 主流程 ----------
  function load(key) {
    var src = SOURCES[key] || SOURCES.sim;
    elSrcPath.textContent = src.path;
    elUpdated.textContent = '加载中…';
    showNote('');

    fetch(src.path + '?t=' + Date.now(), { cache: 'no-store' })
      .then(function (r) {
        if (!r.ok) throw new Error('HTTP ' + r.status);
        return r.text();
      })
      .then(function (text) {
        var parsed = toObjects(parseCSV(text));
        var head = parsed.header;
        var okHead = head.length === 3 && head[0] === 'metric' && head[1] === 'dimension' && head[2] === 'value';

        if (!okHead) {
          throw new Error('表头不是 metric,dimension,value（实际：' + head.join(',') + '）');
        }
        if (!parsed.items.length) throw new Error('CSV 为空');

        var m = buildModel(parsed.items);
        renderKpis(m);
        renderTop(m);
        renderGroups(m);
        renderStatus(m);
        renderHourly(m);
        renderErr5(m);
        renderChecks(m);

        var warn = [];
        if (m.unknownMetrics.length) {
          warn.push('含未识别的 metric：' + esc(m.unknownMetrics.slice(0, 3).join('、')));
        }
        if (m.total === null) {
          warn.push('缺少 total_requests 行，占比按 status_code 合计推算');
        }
        if (m.hourly.length !== HOURLY_ROWS) {
          warn.push('hourly 行数不足 24');
        }
        showNote(warn.length ? warn.join('；') + '（数据仍已渲染，请核对 C 的输出）' : '');

        elUpdated.textContent = '更新于 ' + new Date().toLocaleString('zh-CN') +
                                ' · ' + src.label;
      })
      .catch(function (err) {
        clearAll('未取到 ' + src.path + '（' + err.message + '）');
        elUpdated.textContent = '加载失败';
        var tip = '当前数据源 <code>' + esc(src.path) + '</code> 不可用：' + esc(err.message) + '。<br>' +
                  '若 C 尚未生成统计结果，先在仓库根目录执行 ' +
                  '<code>./analyze.sh --log data/logs/access.log --out out</code>，' +
                  '再刷新本页即可。';
        if (key === 'real') {
          tip += '<br>真实日志结果需要 <code>./analyze.sh --log data/logs/nginx_access.log --out out/real</code>。';
        }
        showNote(tip);
      });
  }

  document.getElementById('btn-reload').addEventListener('click', function () {
    load(elSource.value);
  });
  elSource.addEventListener('change', function () {
    load(elSource.value);
  });

  load(elSource.value || 'sim');
})();
