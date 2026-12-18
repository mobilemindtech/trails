// The page of the console: runs the code by POST, keeps a history.
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var meta = function (name) { var m = document.querySelector("meta[name=" + name + "]"); return m ? m.content : ""; };
  var KEY = "trails-console-history";
  var code = $("code"), runBtn = $("run"), history = $("history");

  function load() { try { return JSON.parse(localStorage.getItem(KEY)) || []; } catch (e) { return []; } }
  function save(list) { localStorage.setItem(KEY, JSON.stringify(list.slice(0, 50))); }
  function fill() {
    while (history.options.length > 1) history.remove(1);
    load().forEach(function (c, i) {
      var o = document.createElement("option");
      o.value = String(i);
      o.textContent = c.replace(/\s+/g, " ").slice(0, 60);
      history.appendChild(o);
    });
  }

  function run() {
    var text = code.value;
    if (!text.trim()) return;
    runBtn.disabled = true;
    $("meta").textContent = "…";
    var rb = $("rollback");
    fetch(meta("console-run"), {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": meta("csrf") },
      body: JSON.stringify({ code: text, rollback: !!(rb && rb.checked) })
    }).then(function (r) {
      if (!r.ok) throw new Error(r.status + " " + r.statusText);
      return r.json();
    }).then(function (r) {
      $("output").textContent = r.output || "";
      $("result").textContent = r.result || "";
      $("error").textContent = r.error || "";
      $("meta").textContent = r.time_ms + " ms" + (r.rolled_back ? " · rollback" : "");
      var list = load().filter(function (c) { return c !== text; });
      list.unshift(text);
      save(list);
      fill();
    }).catch(function (e) {
      $("error").textContent = String(e);
      $("meta").textContent = "";
    }).finally(function () { runBtn.disabled = false; });
  }

  function ask() {
    var prompt = $("prompt"), btn = $("ask");
    if (!prompt.value.trim()) return;
    btn.disabled = true;
    $("meta").textContent = "…";
    fetch(meta("console-ai"), {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": meta("csrf") },
      body: JSON.stringify({ prompt: prompt.value, code: code.value })
    }).then(function (r) {
      return r.json().then(function (j) { if (!r.ok) throw new Error(j.error || r.status); return j; });
    }).then(function (r) {
      // the code goes to the editor: it runs only when the user says so
      code.value = r.code;
      $("meta").textContent = "";
      code.focus();
    }).catch(function (e) {
      $("error").textContent = String(e.message || e);
      $("meta").textContent = "";
    }).finally(function () { btn.disabled = false; });
  }

  if (meta("console-ai")) {
    $("ask").addEventListener("click", ask);
    $("prompt").addEventListener("keydown", function (e) {
      if (e.key === "Enter") { e.preventDefault(); ask(); }
    });
  }

  runBtn.addEventListener("click", run);
  code.addEventListener("keydown", function (e) {
    if ((e.ctrlKey || e.metaKey) && e.key === "Enter") { e.preventDefault(); run(); }
    if (e.key === "Tab") {
      e.preventDefault();
      var s = code.selectionStart;
      code.setRangeText("  ", s, code.selectionEnd, "end");
    }
  });
  history.addEventListener("change", function () {
    if (history.value !== "") code.value = load()[Number(history.value)] || "";
    history.value = "";
    code.focus();
  });
  $("clear").addEventListener("click", function () {
    ["output", "result", "error", "meta"].forEach(function (id) { $(id).textContent = ""; });
  });
  fill();
})();
