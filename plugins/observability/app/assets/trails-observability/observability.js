// The page of observability: reads the numbers every 5 s; the rates are the
// difference between two readings.
(function () {
  "use strict";
  var url = document.querySelector("meta[name=obs-data]").content;
  var $ = function (id) { return document.getElementById(id); };
  var last = null;

  function fmt(n, d) { return Number(n).toLocaleString(undefined, { maximumFractionDigits: d || 0 }); }
  function bytes(n) { return n ? fmt(n / 1048576, 1) + " MB" : "–"; }
  function dur(s) {
    var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
    return (d ? d + "d " : "") + (d || h ? h + "h " : "") + m + "m";
  }
  function cell(row, text, cls) {
    var td = document.createElement("td");
    td.textContent = text;
    if (cls) td.className = cls;
    row.appendChild(td);
  }

  function draw(data) {
    var secs = last ? Math.max(1, data.now - last.now) : 0;
    var before = {};
    if (last) last.routes.forEach(function (r) { before[r.method + " " + r.route] = r.count; });
    $("rps").textContent = last ? fmt((data.requests - last.requests) / secs, 1) : "…";
    $("requests").textContent = fmt(data.requests);
    $("errors").textContent = fmt(data.errors);
    $("inflight").textContent = fmt(data.inflight);
    $("sql").textContent = fmt(data.sql) + (data.sql ? " · " + fmt(data.sql_ms / data.sql, 2) + " ms" : "");
    $("mails").textContent = fmt(data.mails_sent) + (data.mails_failed ? " / " + fmt(data.mails_failed) + " ✗" : "");
    $("rss").textContent = bytes(data.rss);
    $("uptime").textContent = dur(data.uptime);
    $("updated").textContent = new Date(data.now * 1000).toLocaleTimeString();

    var tbody = $("routes");
    tbody.textContent = "";
    data.routes.sort(function (a, b) { return b.count - a.count; }).forEach(function (r) {
      var tr = document.createElement("tr");
      var key = r.method + " " + r.route;
      cell(tr, key);
      cell(tr, fmt(r.count));
      cell(tr, last && key in before ? fmt((r.count - before[key]) / secs, 2) + "/s" : "–");
      cell(tr, fmt(r.errors), r.errors ? "err" : "");
      cell(tr, fmt(r.avg_ms, 2));
      cell(tr, "≤ " + fmt(r.p50_ms));
      cell(tr, "≤ " + fmt(r.p95_ms));
      cell(tr, "≤ " + fmt(r.p99_ms));
      tbody.appendChild(tr);
    });
    var jobs = $("jobs");
    jobs.textContent = "";
    data.jobs.forEach(function (j) {
      var tr = document.createElement("tr");
      cell(tr, j.job);
      cell(tr, fmt(j.done));
      cell(tr, fmt(j.failed), j.failed ? "err" : "");
      cell(tr, fmt(j.avg_ms, 2));
      jobs.appendChild(tr);
    });
    last = data;
  }

  function tick() {
    fetch(url, { credentials: "same-origin" })
      .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then(draw)
      .catch(function (e) { $("updated").textContent = String(e); })
      .finally(function () { setTimeout(tick, 5000); });
  }
  tick();
})();
