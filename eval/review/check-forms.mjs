import { createRequire } from "node:module";
const { parseHTML } = createRequire(
  new URL("../../server/package.json", import.meta.url),
)("linkedom");
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
import vm from "node:vm";
const order = [];
const label = process.argv[2] || "current";
assert(/^[a-zA-Z0-9][a-zA-Z0-9_-]{0,48}$/.test(label));
for (const name of ["A", "B"]) {
  const html = readFileSync(
    new URL(`./private/${label}/Reviewer-${name}.html`, import.meta.url),
    "utf8",
  );
  const { document } = parseHTML(html);
  const scripts = document.querySelectorAll("script");
  const data = JSON.parse(scripts[0].textContent);
  assert.equal(data.reviewer, name);
  assert.equal(data.items.length, 30);
  assert.equal(new Set(data.items.map((q) => q.id)).size, 30);
  assert(
    !/"judge":|"automated":|"model":|"correctness":/.test(
      scripts[0].textContent,
    ),
  );
  order.push(data.items.map((q) => q.id));
  let store = null;
  let download;
  const ctx = vm.createContext({
    document,
    window: { scrollTo() {} },
    URL: class extends URL {
      static createObjectURL(blob) {
        download = blob;
        return "blob:local-test";
      }
      static revokeObjectURL() {}
    },
    Blob,
    setTimeout,
    Option: function (text, value, def, selected) {
      const o = document.createElement("option");
      o.textContent = text;
      o.value = value;
      o.selected = selected;
      return o;
    },
    localStorage: {
      setItem(k, v) {
        store = v;
      },
      getItem() {
        return store;
      },
    },
  });
  vm.runInContext(scripts[1].textContent, ctx);
  const run = (s) => vm.runInContext(s, ctx);
  assert.equal(run("Object.keys(rows).length"), 0);
  run("show(items.findIndex(q=>!q.failed))");
  assert.equal(run("$('scores').querySelectorAll('input').length"), 10);
  assert.equal(run("$('finish').disabled"), true);
  run(
    "for(const f of $('scores').querySelectorAll('fieldset'))f.querySelectorAll('input')[1].onchange()",
  );
  assert.equal(run("answers.filter(ready).length"), 0);
  run("$('notes').value='Synthetic UI test';$('notes').oninput()");
  assert.equal(run("answers.filter(ready).length"), 1);
  const draft = JSON.parse(store);
  assert.equal(draft.reviewer, name);
  run("rows={}");
  ctx.draft = draft;
  run("restore(draft)");
  assert.equal(run("answers.filter(ready).length"), 1);
  assert.throws(() => run("restore({...draft,batch:'other'})"));
  for (let i = 0; i < 30; i++) run("show(" + i + ")");
  run(
    "for(const q of answers)rows[q.id]={correctness:2,clarity:2,support:2}; update()",
  );
  assert.equal(run("$('finish').disabled"), false);
  run("$('finish').onclick()");
  const scores = JSON.parse(await download.text());
  assert.equal(scores.type, "scores");
  assert.equal(scores.reviewer, name);
  assert.equal(scores.batch, data.batch);
  assert.equal(Object.keys(scores.rows).length, run("answers.length"));
  console.log(
    name,
    "verified renders, blind scores, draft restore, validation and export",
  );
}
assert.notDeepEqual(order[0], order[1]);
