// A small editor of Tcl over a <textarea>: colors and indentation.
//
// The functions are pure (text in, text out), so that they run in Node for
// the tests; attach() puts them on a page. The colors are a <pre> behind the
// textarea, whose own text is transparent: what is typed, selected and
// undone is always the textarea's.
(function (root) {
  "use strict";
  var UNIT = "  ";
  var KEYWORDS = {};
  ("after append apply array binary break catch chan clock close concat continue coroutine dict " +
   "encoding eof error eval exec exit expr fconfigure file flush for foreach format gets glob global " +
   "if incr info interp join lappend lassign ledit lindex linsert list llength lmap lpop lrange " +
   "lremove lrepeat lreplace lreverse lsearch lseq lset lsort method my namespace next open package " +
   "proc puts read regexp regsub rename return scan seek self set socket source split string subst " +
   "switch tailcall throw time timerate trace try unset update uplevel upvar variable vwait while " +
   "yield yieldto oo::class oo::define oo::object tcl::mathfunc").split(" ").forEach(function (k) { KEYWORDS[k] = true; });
  // words that go on after the } of a command
  var AFTER = { "else": 1, "elseif": 1, "then": 1, "on": 1, "trap": 1, "finally": 1 };

  var VAR = /\$(?:\{[^}]*\}|(?:::)?\w+(?:::\w+)*)/y;
  var WORD = /[^\s;\\$\[\]{}][^\s;\\$\[\]{}]*/y;
  var SPACE = /[ \t\r]+/y;
  var NUMBER = /^[-+]?(?:0[xX][0-9a-fA-F]+|0[bB][01]+|\d+(?:\.\d*)?(?:[eE][-+]?\d+)?|\.\d+)$/;

  // The text as a list of [type, text]: joined, they are the text again.
  // Types: "" (plain), comment, string, var, keyword, command, name, number,
  // option, escape and bracket (a brace or bracket of the structure).
  function tokenize(src) {
    var out = [], stack = [], i = 0, n = src.length;
    var start = true;      // the next word is a command
    var name = false;      // the next word is the name of a proc or method
    var closed = false;    // the last word ended with }
    function push(type, text) {
      var last = out[out.length - 1];
      if (last && last[0] === type && type !== "bracket") last[1] += text; else out.push([type, text]);
      i += text.length;
    }
    function match(re) { re.lastIndex = i; var m = re.exec(src); return m && m[0]; }

    while (i < n) {
      var c = src[i], top = stack[stack.length - 1], t;
      if (c === "\\") {
        push("escape", src.substr(i, 2));
        if (src[i - 1] !== "\n") { start = false; closed = false; }
        continue;
      }
      if (c === "$" && (t = match(VAR))) { push("var", t); start = false; closed = false; continue; }
      if (top === "\"") {
        if (c === "\"") { stack.pop(); push("string", c); start = false; }
        else if (c === "[") { stack.push(c); push("bracket", c); start = true; }
        else push("string", c);
        continue;
      }
      if (c === "\n" || c === ";") { push("", c); start = true; name = false; closed = false; continue; }
      if ((t = match(SPACE))) { push("", t); continue; }
      if (c === "#" && start) {
        // up to the end of the line; a \ at its end goes on
        var e = i;
        while (e < n && src[e] !== "\n") e += src[e] === "\\" ? 2 : 1;
        push("comment", src.slice(i, Math.min(e, n)));
        continue;
      }
      if (c === "\"" && (i === 0 || /[\s{\[(;]/.test(src[i - 1]))) {
        stack.push(c); push("string", c); start = false; closed = false; continue;
      }
      if (c === "{" || c === "[") {
        stack.push(c); push("bracket", c); start = true; name = false; closed = false; continue;
      }
      if (c === "}" || c === "]") {
        if (top === (c === "}" ? "{" : "[")) { stack.pop(); push("bracket", c); } else push("", c);
        start = false; closed = c === "}"; continue;
      }
      t = match(WORD);
      if (!t) { push("", c); start = false; continue; }
      var type = "";
      if (name) { type = "name"; name = false; }
      else if (closed && AFTER[t]) type = "keyword";
      else if (start && KEYWORDS[t.replace(/^::/, "")]) { type = "keyword"; name = t === "proc" || t === "method"; }
      else if (NUMBER.test(t)) type = "number";
      else if (start && (top !== "{" || t.indexOf("::") >= 0)) type = "command";
      else if (/^-[A-Za-z]/.test(t)) type = "option";
      push(type, t);
      start = false; closed = false;
    }
    return out;
  }

  function indentOf(line) { return /^[ \t]*/.exec(line)[0]; }

  // The brackets of the structure before pos that are still open: the
  // indentation of the line where each one is
  function openBefore(src, pos) {
    var open = [], at = 0, line = 0;
    tokenize(src.slice(0, pos)).forEach(function (t) {
      if (t[0] === "bracket") {
        line = src.lastIndexOf("\n", at - 1) + 1;
        if (t[1] === "{" || t[1] === "[") open.push(indentOf(src.slice(line)));
        else open.pop();
      }
      at += t[1].length;
    });
    return open;
  }

  // An edit: put text in the place of [from, to), then select [start, end)
  function edit(from, to, text, start, end) {
    return { from: from, to: to, text: text, start: start, end: end === undefined ? start : end };
  }

  // Enter: the indentation of the line, one more after an open bracket
  function newline(src, s, e) {
    var line = src.lastIndexOf("\n", s - 1) + 1;
    var before = src.slice(line, s), ind = indentOf(before);
    var last = before.trim().slice(-1), next = src[e] || "";
    if (last === "{" || last === "[") {
      var text = "\n" + ind + UNIT, caret = s + text.length;
      if (next === (last === "{" ? "}" : "]")) text += "\n" + ind;
      return edit(s, e, text, caret);
    }
    return edit(s, e, "\n" + ind, s + 1 + ind.length);
  }

  // } or ] typed first in its line: back to the indentation of its pair.
  // null: nothing special
  function close(src, s, e, ch) {
    var line = src.lastIndexOf("\n", s - 1) + 1;
    if (src.slice(line, s).trim() !== "" || line === s) return null;
    var open = openBefore(src, s);
    if (!open.length) return null;
    var text = open[open.length - 1] + ch;
    return edit(line, e, text, line + text.length);
  }

  // Tab and Shift+Tab: the lines of the selection, or spaces at the caret
  function tab(src, s, e, back) {
    var line = src.lastIndexOf("\n", s - 1) + 1;
    if (!back && src.slice(s, e).indexOf("\n") < 0) return edit(s, e, UNIT, s + UNIT.length);
    // (a selection that ends at the start of a line leaves that line out)
    var last = e > s && src[e - 1] === "\n" ? e - 1 : e;
    var end = src.indexOf("\n", last);
    if (end < 0) end = src.length;
    var first = 0, total = 0;
    var text = src.slice(line, end).split("\n").map(function (l, k) {
      var r = back ? l.replace(/^(?:\t| {1,2})/, "") : l === "" ? l : UNIT + l;
      if (k === 0) first = r.length - l.length;
      total += r.length - l.length;
      return r;
    }).join("\n");
    return edit(line, end, text, Math.max(line, s + first), Math.max(line, e + total));
  }

  // The whole text indented by its brackets. The lines inside a string or
  // after a \ stay as they are
  function reindent(src) {
    var lines = src.split("\n"), marks = [], keep = {}, line = 0;
    tokenize(src).forEach(function (t) {
      if (t[0] === "bracket") { (marks[line] = marks[line] || []).push(t[1]); return; }
      for (var k = 0; k < t[1].length; k++) {
        if (t[1][k] !== "\n") continue;
        line++;
        if (t[0]) keep[line] = true;
      }
    });
    var open = [];
    return lines.map(function (l, k) {
      var body = l.trim(), list = (marks[k] || []).slice(), ind, pair = null;
      var lead = keep[k] ? "" : /^[}\]]*/.exec(body)[0];
      for (var j = 0; j < lead.length && open.length && list.length; j++) { pair = open.pop(); list.shift(); }
      ind = keep[k] ? indentOf(l) : pair !== null ? pair : open.length ? open[open.length - 1] + UNIT : "";
      list.forEach(function (b) { if (b === "{" || b === "[") open.push(ind); else open.pop(); });
      return keep[k] ? l : body === "" ? "" : ind + l.replace(/^[ \t]+/, "");
    }).join("\n");
  }

  // Colors larger texts would make the typing slow
  var MAX = 60000;

  // Turn a textarea into the editor; pre: the element behind it
  function attach(area, pre) {
    var leave = false, frame = 0;

    function paint() {
      frame = 0;
      pre.textContent = "";
      var plain = area.value.length > MAX;
      area.classList.toggle("plain", plain);
      if (plain) return;
      var all = document.createDocumentFragment();
      tokenize(area.value).forEach(function (t) {
        if (!t[0]) { all.appendChild(document.createTextNode(t[1])); return; }
        var s = document.createElement("span");
        s.className = "tcl-" + t[0];
        s.textContent = t[1];
        all.appendChild(s);
      });
      // (a last line that is empty needs something to have its height)
      all.appendChild(document.createTextNode("\n "));
      pre.appendChild(all);
      scroll();
    }
    function later() { if (!frame) frame = requestAnimationFrame(paint); }
    function scroll() { pre.scrollTop = area.scrollTop; pre.scrollLeft = area.scrollLeft; }

    // by the browser, so that Ctrl+Z undoes it
    function apply(ed) {
      area.focus();
      area.setSelectionRange(ed.from, ed.to);
      var done = false;
      try { done = document.execCommand(ed.text === "" ? "delete" : "insertText", false, ed.text); } catch (e) { /* below */ }
      if (!done) area.setRangeText(ed.text, ed.from, ed.to, "end");
      area.setSelectionRange(ed.start, ed.end);
      later();
    }
    function replace(text) {
      if (text !== area.value) apply(edit(0, area.value.length, text, text.length));
    }

    area.addEventListener("input", later);
    area.addEventListener("scroll", scroll);
    area.addEventListener("keydown", function (e) {
      if (e.isComposing) return;
      var s = area.selectionStart, n = area.selectionEnd, ed = null, mod = e.ctrlKey || e.metaKey || e.altKey;
      if (e.key === "Tab" && !mod) {
        // Esc, then Tab: out of the editor, for who uses the keyboard only
        if (leave) { leave = false; return; }
        ed = tab(area.value, s, n, e.shiftKey);
      } else if (e.key === "Enter" && !mod && !e.shiftKey) {
        ed = newline(area.value, s, n);
      } else if ((e.key === "}" || e.key === "]") && !e.ctrlKey && !e.metaKey) {
        // (AltGr, which types } in many keyboards, is Ctrl+Alt in some)
        ed = close(area.value, s, n, e.key);
      } else if (e.altKey && e.shiftKey && e.code === "KeyF") {
        e.preventDefault();
        replace(reindent(area.value));
        return;
      }
      if (e.key !== "Shift") leave = e.key === "Escape";
      if (ed) { e.preventDefault(); apply(ed); }
    });
    paint();
    return { replace: replace, reindent: function () { replace(reindent(area.value)); } };
  }

  var api = { tokenize: tokenize, newline: newline, close: close, tab: tab, reindent: reindent, attach: attach };
  if (typeof module !== "undefined" && module.exports) module.exports = api; else root.TrailsTcl = api;
})(this);
