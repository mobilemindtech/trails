// The page of observability: reads the numbers every 5 s; the rates are the
// difference between two readings.
(function () {
  "use strict";
  var base = document.querySelector("meta[name=obs-path]").content;
  var $ = function (id) { return document.getElementById(id); };
  var last = null;
  var show = "all";

  function fmt(n, d) { return Number(n).toLocaleString(undefined, { maximumFractionDigits: d || 0 }); }
  function bytes(n) { return n ? fmt(n / 1048576, 1) + " MB" : "–"; }
  function dur(s) {
    var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60);
    return (d ? d + "d " : "") + (d || h ? h + "h " : "") + m + "m";
  }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }
  function cell(row, text, cls) { row.appendChild(el("td", cls, text)); }
  function code(row, text) { row.appendChild(el("td", "text")).appendChild(el("code", "", text)); }
  function clock(t) { return new Date(t * 1000).toLocaleTimeString(); }
  function when(t) {
    var d = new Date(t * 1000);
    return d.toDateString() === new Date().toDateString() ? clock(t) : d.toLocaleString();
  }
  function more(row, kind, id) {
    var b = row.appendChild(el("td")).appendChild(el("button", "", document.body.dataset.open));
    b.type = "button";
    b.addEventListener("click", function () { detail(kind, id); });
  }
  function rows(id, list, fill) {
    var body = $(id), focus = body.contains(document.activeElement) ? document.activeElement.closest("tr").dataset.key : null;
    body.textContent = "";
    if (!list.length && body.dataset.empty) {
      var td = body.appendChild(el("tr")).appendChild(el("td", "empty", body.dataset.empty));
      td.colSpan = 9;
    }
    list.forEach(function (item) {
      var tr = body.appendChild(el("tr"));
      tr.dataset.key = item.id;
      fill(tr, item);
      // who uses the keyboard does not lose the place at each reading
      if (focus !== null && focus === String(item.id) && tr.querySelector("button")) tr.querySelector("button").focus({ preventScroll: true });
    });
  }

  // A clean number at or above n, for the top of a scale
  function top(n) {
    if (n <= 1) return 1;
    var p = Math.pow(10, Math.floor(Math.log10(n)));
    return [1, 2, 5, 10].map(function (k) { return k * p; }).filter(function (k) { return k >= n; })[0];
  }
  // Columns, one per minute: item k of each [time, requests, errors, avg_ms]
  function chart(id, minutes, k, digits) {
    var box = $(id), peak = 0, tip = $("tip");
    minutes.forEach(function (m) { peak = Math.max(peak, m[k]); });
    var max = top(peak);
    box.textContent = "";
    box.setAttribute("role", "img");
    box.setAttribute("aria-label", box.previousElementSibling.textContent + ": max " + fmt(peak, digits));
    minutes.forEach(function (m) {
      var slot = box.appendChild(el("div", "slot"));
      if (m[k] > 0) slot.appendChild(el("div", "bar")).style.height = Math.max(2, m[k] / max * 100) + "%";
      slot.addEventListener("mousemove", function (e) {
        tip.textContent = new Date(m[0] * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) + " · " + fmt(m[k], digits);
        tip.hidden = false;
        tip.style.left = Math.min(e.clientX + 12, innerWidth - tip.offsetWidth - 4) + "px";
        tip.style.top = e.clientY - 32 + "px";
      });
    });
    box.onmouseleave = function () { tip.hidden = true; };
    box.appendChild(el("span", "axis max", fmt(max)));
    [["from", minutes[0]], ["to", minutes[minutes.length - 1]]].forEach(function (p) {
      box.appendChild(el("span", "axis " + p[0], new Date(p[1][0] * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })));
    });
  }

  function detail(kind, id) {
    fetch(base + "/" + kind + "/" + id, { credentials: "same-origin" }).then(function (r) {
      return r.json().then(function (d) { if (!r.ok) throw new Error(d.error || r.status); return d; });
    }).then(function (d) {
      $("detail-spans").textContent = "";
      if (kind === "error") {
        $("detail-title").textContent = d.message;
        $("detail-meta").textContent = d.where + " · " + fmt(d.count) + "× · " + when(d.first) + " – " + when(d.last) + (d.trace ? " · trace " + d.trace : "");
        $("detail-text").textContent = d.stack;
      } else {
        $("detail-title").textContent = d.method + " " + d.path + " → " + d.status;
        $("detail-meta").textContent = when(d.time) + " · " + fmt(d.ms, 2) + " ms · SQL " + fmt(d.sql) + " / " + fmt(d.sql_ms, 2) + " ms · trace " + d.trace;
        $("detail-text").textContent = d.error;
        // where in the time of the request each statement was
        d.spans.forEach(function (s) {
          var box = $("detail-spans").appendChild(el("div", "span" + (s.ok ? "" : " failed")));
          box.appendChild(el("div", "muted", (s.ok ? "" : "✗ ") + "+" + fmt(s.at_ms, 2) + " ms · " + fmt(s.ms, 2) + " ms"));
          var fill = box.appendChild(el("div", "track")).appendChild(el("div", "fill"));
          var from = Math.min(100, s.at_ms / Math.max(d.ms, 0.01) * 100);
          fill.style.marginLeft = from + "%";
          fill.style.width = Math.min(100 - from, s.ms / Math.max(d.ms, 0.01) * 100) + "%";
          box.appendChild(el("code", "", s.sql));
        });
        if (d.sql > d.spans.length) $("detail-spans").appendChild(el("p", "muted", "+ " + fmt(d.sql - d.spans.length)));
      }
      if (!$("detail").open) $("detail").showModal();
    }).catch(function (e) { $("updated").textContent = String(e.message || e); });
  }

  function drawLast(list) {
    list = list.slice();
    if (show === "slow") list.sort(function (a, b) { return b.ms - a.ms; });
    if (show === "errors") list = list.filter(function (r) { return r.status >= 500 || r.error; });
    rows("last", list, function (tr, r) {
      cell(tr, r.method + " " + r.path, "text");
      cell(tr, r.status, r.status >= 500 ? "err" : "");
      cell(tr, fmt(r.ms, 2));
      cell(tr, fmt(r.sql));
      cell(tr, fmt(r.sql_ms, 2));
      cell(tr, r.user);
      cell(tr, when(r.time));
      more(tr, "request", r.id);
    });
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

    chart("chart-requests", data.minutes, 1);
    chart("chart-errors", data.minutes, 2);
    chart("chart-ms", data.minutes, 3, 2);
    rows("error_list", data.error_list, function (tr, e) {
      cell(tr, e.message, "text");
      cell(tr, e.where, "text");
      cell(tr, fmt(e.count));
      cell(tr, when(e.last));
      more(tr, "error", e.id);
    });
    drawLast(data.last);
    rows("sql_top", data.sql_top, function (tr, s) {
      code(tr, s.sql);
      cell(tr, fmt(s.count));
      cell(tr, fmt(s.errors), s.errors ? "err" : "");
      cell(tr, fmt(s.total_ms, 1));
      cell(tr, fmt(s.avg_ms, 2));
      cell(tr, fmt(s.max_ms, 2));
    });
    $("queue").textContent = data.queue
      ? $("queue").dataset.text.replace(/\{(\w+)\}/g, function (m, k) { return fmt(data.queue[k]); }) : "";
    $("app-section").hidden = !data.app.length;
    rows("app", data.app, function (tr, m) {
      cell(tr, m.name + (m.labels ? "{" + m.labels + "}" : ""), "text");
      cell(tr, m.type);
      cell(tr, m.type === "summary" ? fmt(m.count) + "× · avg " + fmt(m.value / m.count, 3) : fmt(m.value, 3));
    });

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
    fetch(base + "/data", { credentials: "same-origin" })
      .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then(draw)
      .catch(function (e) { $("updated").textContent = String(e); })
      .finally(function () { setTimeout(tick, 5000); });
  }
  document.querySelectorAll("input[name=show]").forEach(function (i) {
    i.addEventListener("change", function () { show = i.value; if (last) drawLast(last.last); });
  });
  tick();
})();
