/* LogOps 静态看板
 * 数据格式固定三列：metric,dimension,value
 * 六类 metric：total_requests / unique_ips / top_url / status_code / error_5xx / hourly
 */
(function () {
  "use strict";

  var SOURCES = {
    demo: "/data/demo/summary.csv",
    real: "/data/real/summary.csv"
  };

  var CURRENT = "demo";
  var HOURS = [];
  for (var h = 0; h < 24; h++) HOURS.push((h < 10 ? "0" : "") + h);

  var $ = function (id) { return document.getElementById(id); };

  /* ---------------- CSV 解析：支持引号、引号内逗号、CRLF、BOM ---------------- */
  function parseCSV(text) {
    text = String(text).replace(/^\uFEFF/, "");
    var rows = [], row = [], field = "", inQuote = false, i = 0, c;

    for (; i < text.length; i++) {
      c = text[i];
      if (inQuote) {
        if (c === '"') {
          if (text[i + 1] === '"') { field += '"'; i++; }
          else { inQuote = false; }
        } else { field += c; }
        continue;
      }
      if (c === '"') { inQuote = true; continue; }
      if (c === ",") { row.push(field); field = ""; continue; }
      if (c === "\r") { continue; }
      if (c === "\n") { row.push(field); rows.push(row); row = []; field = ""; continue; }
      field += c;
    }
    if (field.length > 0 || row.length > 0) { row.push(field); rows.push(row); }

    return rows.filter(function (r) {
      return r.length > 1 || (r.length === 1 && r[0].trim() !== "");
    });
  }

  /* ---------------- 建模：把行数据转成六类指标 ---------------- */
  function buildModel(rows, issues) {
    var model = {
      total: null,
      uniqueIps: null,
      topUrl: [],
      status: [],
      err5xx: [],
      hourly: new Array(24).fill(0),
      hourlySeen: new Array(24).fill(false),
      rows: 0
    };
    var skipped = 0;

    rows.forEach(function (r, idx) {
      if (idx === 0 && /metric/i.test(r[0])) return;      // 表头

      var metric = (r[0] || "").trim();
      var dim = (r[1] || "").trim();
      var raw = (r[2] || "").trim();
      var val = Number(raw);

      if (!metric) { skipped++; return; }
      if (raw === "" || isNaN(val)) { skipped++; return; }

      model.rows++;

      switch (metric) {
        case "total_requests":
          model.total = val;
          break;
        case "unique_ips":
          model.uniqueIps = val;
          break;
        case "top_url":
          model.topUrl.push({ name: dim, value: val });
          break;
        case "status_code":
          model.status.push({ name: dim, value: val });
          break;
        case "error_5xx":
          model.err5xx.push({ name: dim, value: val });
          break;
        case "hourly":
          var hh = dim.length === 1 ? "0" + dim : dim;
          var pos = HOURS.indexOf(hh);
          if (pos >= 0) {
            model.hourly[pos] += val;
            model.hourlySeen[pos] = true;
          } else {
            skipped++;
          }
          break;
        default:
          skipped++;
      }
    });

    if (skipped > 0) issues.push("有 " + skipped + " 行 metric/dimension/value 非法或缺失，已跳过");

    var missingHours = HOURS.filter(function (_, i) { return !model.hourlySeen[i]; });
    if (model.rows > 0 && missingHours.length > 0) {
      issues.push("hourly 缺少 " + missingHours.length + " 个小时（" + missingHours.slice(0, 6).join("、") +
        (missingHours.length > 6 ? "…" : "") + "），已按 0 补齐");
    }

    model.topUrl.sort(function (a, b) { return b.value - a.value; });
    model.status.sort(function (a, b) { return b.value - a.value; });
    model.err5xx.sort(function (a, b) { return b.value - a.value; });

    return model;
  }

  /* ---------------- 渲染 ---------------- */
  function fmt(n) {
    if (n === null || n === undefined || isNaN(n)) return "—";
    return Number(n).toLocaleString("zh-CN");
  }

  function renderBars(el, list, opts) {
    opts = opts || {};
    el.innerHTML = "";
    if (!list.length) {
      el.innerHTML = '<div class="empty">暂无该类指标</div>';
      return;
    }
    var max = list.reduce(function (m, it) { return Math.max(m, it.value); }, 0) || 1;
    var limit = opts.limit || list.length;

    list.slice(0, limit).forEach(function (it) {
      var pct = Math.max(2, (it.value / max) * 100);
      var cls = "";
      if (opts.colorByCode) {
        var code = parseInt(it.name, 10);
        if (code >= 500) cls = " bad";
        else if (code >= 400) cls = " warn";
      }
      var row = document.createElement("div");
      row.className = "bar-row";
      row.innerHTML =
        '<div class="label" title="' + escapeHtml(it.name) + '">' + escapeHtml(it.name) + "</div>" +
        '<div class="track"><div class="fill' + cls + '" style="width:' + pct.toFixed(1) + '%"></div></div>' +
        '<div class="num">' + fmt(it.value) + "</div>";
      el.appendChild(row);
    });
  }

  function renderHourly(el, hourly) {
    el.innerHTML = "";
    var max = hourly.reduce(function (m, v) { return Math.max(m, v); }, 0) || 1;

    hourly.forEach(function (v, i) {
      var col = document.createElement("div");
      col.className = "hour-col" + (v === 0 ? " zero" : "");
      var hPct = (v / max) * 100;
      col.innerHTML =
        '<div class="bar" style="height:' + hPct.toFixed(1) + '%" title="' + HOURS[i] + " 时：" + fmt(v) + '"></div>' +
        '<span class="tick">' + HOURS[i] + "</span>";
      el.appendChild(col);
    });
  }

  function escapeHtml(s) {
    return String(s).replace(/[&<>"']/g, function (ch) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch];
    });
  }

  function renderChecks(model, issues, loadOk) {
    var el = $("checks");
    el.innerHTML = "";
    var items = [];

    if (!loadOk) {
      items.push({ s: "na", t: "数据源", m: "文件缺失或为空，无法校验" });
    } else {
      var sumHour = model.hourly.reduce(function (a, b) { return a + b; }, 0);
      var sumCode = model.status.reduce(function (a, b) { return a + b; }, 0);

      items.push({
        s: model.total === null ? "na" : "ok",
        t: "total_requests",
        m: model.total === null ? "缺失" : fmt(model.total)
      });

      items.push({
        s: model.total === null ? "na" : (sumHour === model.total ? "ok" : "ng"),
        t: "hourly 合计",
        m: fmt(sumHour) + (model.total === null ? "" : (sumHour === model.total ? " = 总数，一致" : " ≠ 总数 " + fmt(model.total)))
      });

      items.push({
        s: model.total === null ? "na" : (sumCode === model.total ? "ok" : "ng"),
        t: "status_code 合计",
        m: fmt(sumCode) + (model.total === null ? "" : (sumCode === model.total ? " = 总数，一致" : " ≠ 总数 " + fmt(model.total)))
      });

      items.push({
        s: model.err5xx.length ? "ok" : "na",
        t: "5xx 明细",
        m: model.err5xx.length ? model.err5xx.length + " 条" : "无 5xx 记录"
      });
    }

    items.concat(issues.map(function (t) { return { s: "ng", t: "异常", m: t }; }))
      .forEach(function (it) {
        var li = document.createElement("li");
        li.innerHTML = '<span class="tag ' + it.s + '">' +
          (it.s === "ok" ? "通过" : it.s === "ng" ? "警告" : "无数据") +
          "</span><span>" + escapeHtml(it.t) + "：" + escapeHtml(it.m) + "</span>";
        el.appendChild(li);
      });
  }

  function clearView() {
    ["kpi-total", "kpi-ips", "kpi-5xx", "kpi-codes"].forEach(function (id) { $(id).textContent = "—"; });
    $("top-url").innerHTML = '<div class="empty">暂无数据</div>';
    $("status-code").innerHTML = '<div class="empty">暂无数据</div>';
    $("err5xx").innerHTML = '<div class="empty">暂无数据</div>';
    $("hourly").innerHTML = "";
  }

  function showBanner(text, isError) {
    var b = $("banner");
    if (!text) { b.hidden = true; return; }
    b.hidden = false;
    b.textContent = text;
    b.className = "banner" + (isError ? " error" : "");
  }

  /* ---------------- 主流程 ---------------- */
  function load(srcKey) {
    var url = SOURCES[srcKey];
    var issues = [];

    $("meta-line").textContent = "数据源：" + url + " · 加载中…";
    showBanner("");

    fetch(url + "?t=" + Date.now(), { cache: "no-store" })
      .then(function (res) {
        if (res.status === 404) return null;
        if (!res.ok) throw new Error("HTTP " + res.status);
        return res.text();
      })
      .then(function (text) {
        if (text === null) {
          clearView();
          $("meta-line").textContent = "数据源：" + url + " · 文件不存在";
          showBanner("统计结果尚未生成（" + url + " 不存在）。请先运行分析脚本，或切换到其他数据源。", true);
          renderChecks(null, [], false);
          return;
        }
        if (!text.trim()) {
          clearView();
          $("meta-line").textContent = "数据源：" + url + " · 文件为空";
          showBanner("统计结果文件为空，可能分析任务正在写入或执行失败。", true);
          renderChecks(null, [], false);
          return;
        }

        var rows = parseCSV(text);
        if (rows.length <= 1) {
          clearView();
          $("meta-line").textContent = "数据源：" + url + " · 无有效记录";
          showBanner("文件只有表头或内容无法解析。", true);
          renderChecks(null, [], false);
          return;
        }

        var model = buildModel(rows, issues);

        $("kpi-total").textContent = fmt(model.total);
        $("kpi-ips").textContent = fmt(model.uniqueIps);
        $("kpi-5xx").textContent = fmt(model.err5xx.reduce(function (a, b) { return a + b.value; }, 0));
        $("kpi-codes").textContent = fmt(model.status.length);

        renderBars($("top-url"), model.topUrl, { limit: 10 });
        renderBars($("status-code"), model.status, { colorByCode: true });
        renderBars($("err5xx"), model.err5xx);
        renderHourly($("hourly"), model.hourly);
        renderChecks(model, issues, true);

        var now = new Date();
        $("meta-line").textContent = "数据源：" + url + " · " + model.rows + " 行 · 渲染于 " +
          now.toLocaleTimeString("zh-CN", { hour12: false });

        if (issues.length) showBanner("数据存在 " + issues.length + " 处异常，详见页面底部「数据自校验」。");
      })
      .catch(function (err) {
        clearView();
        $("meta-line").textContent = "数据源：" + url + " · 加载失败";
        showBanner("加载失败：" + err.message + "。请确认容器内 /data 挂载是否正常。", true);
        renderChecks(null, [], false);
      });
  }

  function bindSwitch() {
    var btns = document.querySelectorAll(".switch button[data-src]");
    Array.prototype.forEach.call(btns, function (btn) {
      btn.addEventListener("click", function () {
        CURRENT = btn.getAttribute("data-src");
        Array.prototype.forEach.call(btns, function (b) { b.classList.remove("active"); });
        btn.classList.add("active");
        load(CURRENT);
      });
    });
    $("btn-refresh").addEventListener("click", function () { load(CURRENT); });
  }

  document.addEventListener("DOMContentLoaded", function () {
    bindSwitch();
    load(CURRENT);
  });
})();