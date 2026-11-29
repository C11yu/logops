/* 原生 JS，无依赖，无 CDN。
 * 数据源：同目录 summary.csv（字段由 C 第二周定稿，这里按“取值器”方式兼容）
 */
(function () {
  'use strict';

  var CSV_PATH = 'summary.csv';

  // ---------- CSV 解析（支持引号包裹与转义 ""） ----------
  function parseCSV(text) {
    var rows = [];
    var row = [];
    var cur = '';
    var inQuote = false;
    for (var i = 0; i < text.length; i++) {
      var ch = text[i];
      if (inQuote) {
        if (ch === '"') {
          if (text[i + 1] === '"') { cur += '"'; i++; }
          else { inQuote = false; }
        } else { cur += ch; }
      } else if (ch === '"') {
        inQuote = true;
      } else if (ch === ',') {
        row.push(cur); cur = '';
      } else if (ch === '\n') {
        row.push(cur); rows.push(row); row = []; cur = '';
      } else if (ch === '\r') {
        // 忽略
      } else {
        cur += ch;
      }
    }
    if (cur !== '' || row.length) { row.push(cur); rows.push(row); }
    // 去掉全空行
    return rows.filter(function (r) {
      return r.some(function (c) { return String(c).trim() !== ''; });
    });
  }

  // ---------- 字段取值器：字段名未定稿前按候选名匹配 ----------
  var FIELD_ALIASES = {
    total:      ['total_requests', 'requests', 'lines', 'total', '请求数'],
    paths:      ['path', 'url', 'endpoint', '路径'],
    count:      ['count', 'requests', 'freq', 'cnt', '次数', '请求数'],
    status:     ['status', 'status_code', 'code', '状态码'],
    err_rate:   ['error_rate', 'err_rate', '5xx_rate', '错误率'],
    p95:        ['p95', 'p95_ms', 'latency_p95', 'p95 延迟'],
    disk:       ['disk_used_pct', 'disk', 'disk_pct', '磁盘使用率'],
    mem:        ['mem_used_pct', 'memory', 'mem_pct', '内存使用率'],
    window:     ['window', 'period', 'time_range', '统计区间']
  };

  function pick(row, keys) {
    for (var i = 0; i < keys.length; i++) {
      for (var k in row) {
        if (Object.prototype.hasOwnProperty.call(row, k)) {
          if (String(k).toLowerCase() === keys[i].toLowerCase()) return row[k];
        }
      }
    }
    return undefined;
  }

  function rowsToObjects(rows) {
    if (!rows.length) return [];
    var head = rows[0];
    return rows.slice(1).map(function (r) {
      var o = {};
      head.forEach(function (h, idx) { o[String(h).trim()] = (r[idx] || '').trim(); });
      return o;
    });
  }

  function toNum(v) {
    if (v === undefined || v === null || v === '') return null;
    var n = Number(String(v).replace(/[%,\s]/g, ''));
    return isFinite(n) ? n : null;
  }

  function fmt(n) {
    if (n === null) return '—';
    return n.toLocaleString('zh-CN');
  }

  // ---------- 渲染 ----------
  var elKpi = document.getElementById('kpis');
  var elTop = document.querySelector('#topn tbody');
  var elStatus = document.querySelector('#status tbody');
  var elUpdated = document.getElementById('updated');

  function kpi(label, value, unit, level) {
    var cls = 'kpi' + (level ? ' is-' + level : '');
    var u = unit ? '<span class="unit">' + unit + '</span>' : '';
    return '<div class="' + cls + '"><div class="label">' + label + '</div>' +
           '<div class="value">' + value + u + '</div></div>';
  }

  function renderKpis(kv) {
    var parts = [];
    var total = toNum(kv.total);
    parts.push(kpi('总请求数', fmt(total), '条'));

    var err = toNum(kv.err_rate);
    if (err !== null) {
      parts.push(kpi('5xx 错误率', err.toFixed(2), '%', err >= 5 ? 'bad' : (err >= 1 ? 'warn' : '')));
    }

    var p95 = toNum(kv.p95);
    if (p95 !== null) {
      parts.push(kpi('P95 延迟', fmt(p95), 'ms', p95 >= 800 ? 'warn' : ''));
    }

    var disk = toNum(kv.disk);
    if (disk !== null) {
      parts.push(kpi('磁盘使用率', disk.toFixed(1), '%', disk >= 90 ? 'bad' : (disk >= 80 ? 'warn' : '')));
    }

    var mem = toNum(kv.mem);
    if (mem !== null) {
      parts.push(kpi('内存使用率', mem.toFixed(1), '%', mem >= 90 ? 'bad' : (mem >= 80 ? 'warn' : '')));
    }

    var win = kv.window;
    if (win) parts.push(kpi('统计区间', win, ''));
    else parts.push(kpi('生成时间', new Date().toLocaleString('zh-CN'), ''));

    elKpi.innerHTML = parts.join('');
  }

  function renderTable(tbody, list, keyA, keyB, totalForShare) {
    if (!list.length) {
      tbody.innerHTML = '<tr><td colspan="4" class="empty">summary.csv 中未找到对应字段</td></tr>';
      return;
    }
    var html = list.map(function (r, i) {
      var share = totalForShare ? (toNum(r[keyB]) / totalForShare) * 100 : null;
      return '<tr><td class="num">' + (i + 1) + '</td><td>' + r[keyA] + '</td>' +
             '<td class="num">' + fmt(toNum(r[keyB])) + '</td>' +
             '<td class="num">' + (share === null ? '—' : share.toFixed(1) + '%') + '</td></tr>';
    });
    tbody.innerHTML = html.join('');
  }

  // ---------- 主流程 ----------
  function load() {
    elUpdated.textContent = '加载中…';
    fetch(CSV_PATH + '?t=' + Date.now(), { cache: 'no-store' })
      .then(function (r) {
        if (!r.ok) throw new Error('HTTP ' + r.status);
        return r.text();
      })
      .then(function (text) {
        var rows = parseCSV(text);
        var objs = rowsToObjects(rows);

        // 1) 键值样式：形如 metric,value
        var kv = {};
        objs.forEach(function (o) {
          var k = Object.keys(o)[0];
          var v = Object.keys(o)[1];
          if (k !== undefined && v !== undefined) kv[k.trim()] = o[v];
        });

        // 2) 若是长表（同一文件里有 path/count 等列），按列聚合
        var pathField = pick(objs[0] || {}, FIELD_ALIASES.paths);
        var cntField = pick(objs[0] || {}, FIELD_ALIASES.count);
        var codeField = pick(objs[0] || {}, FIELD_ALIASES.status);

        var aggPath = {}, aggCode = {};
        if (pathField) {
          objs.forEach(function (o) {
            var name = o[pathField];
            if (!name) return;
            aggPath[name] = (aggPath[name] || 0) + (toNum(o[cntField]) || 1);
          });
        }
        if (codeField) {
          objs.forEach(function (o) {
            var c = o[codeField];
            if (!c) return;
            aggCode[c] = (aggCode[c] || 0) + (toNum(o[cntField]) || 1);
          });
        }

        // 5xx 占比在没有现成指标时，从状态码聚合结果推算
        var errRate = pick(kv, FIELD_ALIASES.err_rate);
        if (errRate === undefined && Object.keys(aggCode).length) {
          var all = Object.keys(aggCode).reduce(function (a, k) { return a + aggCode[k]; }, 0);
          var e5 = 0;
          Object.keys(aggCode).forEach(function (k) {
            if (String(k).charAt(0) === '5') e5 += aggCode[k];
          });
          errRate = all ? (e5 / all) * 100 : undefined;
        }

        var totalAll = Object.keys(aggPath).length
          ? Object.values(aggPath).reduce(function (a, b) { return a + b; }, 0)
          : null;

        renderKpis({
          total: pick(kv, FIELD_ALIASES.total) !== undefined
            ? pick(kv, FIELD_ALIASES.total) : totalAll,
          err_rate: errRate,
          p95: pick(kv, FIELD_ALIASES.p95),
          disk: pick(kv, FIELD_ALIASES.disk),
          mem: pick(kv, FIELD_ALIASES.mem),
          window: pick(kv, FIELD_ALIASES.window)
        });

        var topList = Object.keys(aggPath).map(function (k) {
          return { name: k, count: aggPath[k] };
        }).sort(function (a, b) { return b.count - a.count; }).slice(0, 10)
          .map(function (r) { return { path: r.name, count: r.count }; });

        var codeList = Object.keys(aggCode).map(function (k) {
          return { status: k, count: aggCode[k] };
        }).sort(function (a, b) { return b.count - a.count; });

        renderTable(elTop, topList, 'path', 'count', totalAll);
        renderTable(elStatus, codeList, 'status', 'count', totalAll);

        elUpdated.textContent = '更新于 ' + new Date().toLocaleString('zh-CN');
      })
      .catch(function (err) {
        elKpi.innerHTML = '<div class="kpi is-bad"><div class="label">数据加载失败</div>' +
                          '<div class="value" style="font-size:14px">' + err.message + '</div></div>';
        elUpdated.textContent = '未获取到 summary.csv';
      });
  }

  document.getElementById('btn-reload').addEventListener('click', load);
  load();
})();
