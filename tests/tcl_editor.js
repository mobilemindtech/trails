// The colors and the indentation of the console: node tests/tcl_editor.js
"use strict";
const assert = require("node:assert");
const ed = require("../plugins/console/app/assets/trails-console/tcl-editor.js");

const show = (s) => ed.tokenize(s).filter((t) => t[0]).map((t) => t[0] + ":" + t[1]).join(" ");
// | is the caret, or both ends of the selection
function on(text, fn) {
  const s = text.indexOf("|"), rest = text.slice(0, s) + text.slice(s + 1);
  const e = rest.indexOf("|"), src = e < 0 ? rest : rest.slice(0, e) + rest.slice(e + 1);
  const r = fn(src, s, e < 0 ? s : e);
  if (!r) return null;
  const out = src.slice(0, r.from) + r.text + src.slice(r.to);
  return r.start === r.end ? out.slice(0, r.start) + "|" + out.slice(r.start)
    : out.slice(0, r.start) + "|" + out.slice(r.start, r.end) + "|" + out.slice(r.end);
}
const eq = assert.strictEqual;

// ---- colors
eq(show("set x 42"), "keyword:set number:42");
eq(show("# note\nset a 1 ;# end"), "comment:# note keyword:set number:1 comment:# end");
eq(show("list a#b #c"), "keyword:list");
eq(show("proc add {a b} {}"), "keyword:proc name:add bracket:{ bracket:} bracket:{ bracket:}");
eq(show("puts -nonewline \"a $b [llength $c] \\n\""),
  "keyword:puts option:-nonewline string:\"a  var:$b string:  bracket:[ keyword:llength var:$c bracket:] string:  escape:\\n string:\"");
eq(show("::domain::Product count"), "command:::domain::Product");
eq(show("set $a(x) ${b c}"), "keyword:set var:$a var:${b c}");
eq(show("if {$x} {} else {}").includes("keyword:else"), true);
eq(show("list else"), "keyword:list");
// joined, the tokens are the text, whatever it is (unclosed things too)
const bits = ["{", "}", "[", "]", "\"", "$", "$x", "${", "\\", "\n", " ", "#", ";", "set", "é", "😀", "-a", "1.5", "\t", "\r\n", "("];
let seed = 7;
const rnd = (n) => (seed = (seed * 1103515245 + 12345) % 2147483648) % n;
for (let k = 0; k < 20000; k++) {
  let s = "";
  for (let j = rnd(14); j >= 0; j--) s += bits[rnd(bits.length)];
  eq(ed.tokenize(s).map((t) => t[1]).join(""), s);
  // only spaces at the start of lines change, and once is enough
  const r = ed.reindent(s), strip = (x) => x.split("\n").map((l) => l.trim()).join("\n");
  eq(strip(r), strip(s));
  eq(ed.reindent(r), r, JSON.stringify(s));
}
const big = "if {$x} {\n puts \"[list 1 2]\"\n}\n".repeat(1800), t0 = Date.now();
ed.tokenize(big);
assert(Date.now() - t0 < 500, "slow");
ed.tokenize("[{".repeat(30000));

// ---- indentation
eq(on("  set a 1|", ed.newline), "  set a 1\n  |");
eq(on("if {1} {|", ed.newline), "if {1} {\n  |");
eq(on("  if {1} {|}", ed.newline), "  if {1} {\n    |\n  }");
const close = (s, a, b) => ed.close(s, a, b, "}");
eq(on("  if {1} {\n    x\n    |", close), "  if {1} {\n    x\n  }|");
eq(on("set a {|", close), null);
eq(on("    |", close), null);
const tab = (s, a, b) => ed.tab(s, a, b, false), back = (s, a, b) => ed.tab(s, a, b, true);
eq(on("a|b", tab), "a  |b");
eq(on("|a\n\nb|\nc", tab), "  |a\n\n  b|\nc");
eq(on("|a\n|b", tab), "  |a\n|b");
eq(on("  |a\n b|\n  c", back), "|a\nb|\n  c");
eq(on("  a|", back), "a|");
eq(ed.reindent("proc f {} {\nif {1} {\n      x\n} else {\n\n y\n}\n  }"),
  "proc f {} {\n  if {1} {\n    x\n  } else {\n\n    y\n  }\n}");
eq(ed.reindent("foreach a {1} { if {$a} {\nx\n}}"), "foreach a {1} { if {$a} {\n  x\n}}");
eq(ed.reindent("set s \"a\n   b\"\n  x"), "set s \"a\n   b\"\nx");
eq(ed.reindent("puts \"a {\"\n  b"), "puts \"a {\"\nb");
console.log("ok");
