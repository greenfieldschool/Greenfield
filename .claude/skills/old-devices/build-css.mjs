// Writes public/old-browsers.css: layout fallbacks for browsers without `gap` in flex rows, inset, aspect-ratio, dvh/svh or
// <dialog> (Safari before 15.4). Only old browsers load it. Run it again after using a new gap-*, aspect-* or
// screen-height class:   node .claude/skills/old-devices/build-css.mjs
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "../../..");
const walk = (d) => readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(join(d, e.name)) : /\.tsx?$/.test(e.name) ? [join(d, e.name)] : []));
const src = walk(join(root, "src")).filter((f) => !f.includes("design-preview")).map((f) => readFileSync(f, "utf8")).join("\n");
const uniq = (re) => [...new Set(src.match(re) ?? [])].sort();
const esc = (c) => c.replace(/[^a-zA-Z0-9_-]/g, "\\$&");
const SCREEN = { sm: 640, md: 768, lg: 1024, xl: 1280 };
const size = (v) => (v.startsWith("[") ? v.slice(1, -1) : `${Number(v) / 4}rem`);
const K = "html.gf-old ";
const NEXT = ">*:not(:last-child)";
const at = (bp, css) => (bp ? `@media (min-width:${SCREEN[bp]}px){${css}}` : css);
const out = [];

// 1. Space between items in a flex row, column or wrapping row (grids already work).
out.push("@supports not (inset:0px){");
const gaps = uniq(/(?<![\w-])(?:(?:sm|md|lg|xl):)?gap(?:-[xy])?-(?:\[[^\]\s]+\]|\d+(?:\.\d+)?)(?![\w.])/g)
  .map((c) => {
    const [, bp, axis, v] = c.match(/^(?:(\w+):)?gap(?:-([xy]))?-(.+)$/);
    return { c, bp, axis, v: size(v) };
  })
  .sort((a, b) => (SCREEN[a.bp] ?? 0) - (SCREEN[b.bp] ?? 0));
for (const { c, bp, axis, v } of gaps) {
  const g = `.${esc(c)}`;
  const row = axis !== "y", col = axis !== "x";
  const FLEX = [".flex", ".inline-flex"];
  const each = (tail) => FLEX.map((f) => K + f + tail).join(",");
  let css = "";
  if (row) css += `${each(`${g}:not(.flex-col):not(.flex-col-reverse)${NEXT}`)}{margin-right:${v}}`;
  // An icon followed by plain words: the icon is the only element, so the rule above misses it.
  if (row) css += `${each(`${g}:not(.flex-col)>svg:first-child`)}{margin-right:${v}}`;
  if (col) css += `${each(`.flex-col${g}${NEXT}`)}{margin-bottom:${v}}${each(`.flex-wrap${g}>*`)}{margin-bottom:${v}}`;
  out.push(at(bp, css));
  // A column on phones that becomes a row on wider screens.
  for (const b of Object.keys(SCREEN)) {
    if (!src.includes(`${b}:flex-row`)) continue;
    out.push(at(SCREEN[bp] > SCREEN[b] ? bp : b, `${each(`.flex-col.${esc(`${b}:flex-row`)}${g}${NEXT}`)}{${row ? `margin-right:${v};` : ""}margin-bottom:0}`));
  }
}
// Layers that fill the screen or their box. No "html.gf-old" here: this file loads before the site's own styles, so a
// class such as top-16 on the same element still wins.
for (const c of uniq(/(?<![\w-])(?:(?:sm|md|lg|xl):)?inset-(?:\d+(?:\.\d+)?|\[[^\]\s]+\])/g)) {
  const [, bp, v] = c.match(/^(?:(\w+):)?inset-(.+)$/);
  out.push(at(bp, `.${esc(c)}{top:${size(v)};right:${size(v)};bottom:${size(v)};left:${size(v)}}`));
}
out.push("}");

// 2. Picture frames that keep their shape.
out.push("@supports not (aspect-ratio:1/1){");
for (const c of uniq(/(?<![\w-])aspect-(?:square|\[\d+\/\d+\])/g)) {
  const [a, b] = c === "aspect-square" ? [1, 1] : c.match(/\d+/g).map(Number);
  out.push(`${K}.${esc(c)}::before{content:"";display:block;padding-top:${((b / a) * 100).toFixed(3)}%}`);
  // The drawing box is a canvas, which can't have ::before.
  out.push(`${K}canvas.${esc(c)}{height:14rem}`);
}
out.push(`${K}.gf-certificate-sheet::before{display:none}${K}.gf-certificate-sheet{min-height:70.7vw}`);
out.push("}");

// 3. Heights measured from the visible screen.
out.push("@supports not (height:100dvh){");
for (const c of uniq(/(?<![\w-])(?:(?:sm|md|lg|xl):)?(?:min-h|max-h|h)-\[[^\]\s]*[ds]vh[^\]\s]*\]/g)) {
  const [, bp, prop, v] = c.match(/^(?:(\w+):)?(min-h|max-h|h)-\[(.+)\]$/);
  const name = { h: "height", "min-h": "min-height", "max-h": "max-height" }[prop];
  const val = v.replace(/[ds]vh/g, "vh").replace(/(?<=[\w)])([-+])(?=[\d(])/g, " $1 ");
  out.push(at(bp, `${K}.${esc(c)}{${name}:${val}}`));
}
out.push("}");

// 4. Pop-up boxes in browsers that don't know <dialog> (old-browsers.js opens and closes them).
out.push(`${K}dialog{color:#0f172a}${K}dialog:not([open]){display:none}${K}dialog[open]{display:block;position:fixed;top:5vh;left:0;right:0;z-index:1000;margin-left:auto;margin-right:auto;box-shadow:0 0 0 200vmax rgba(15,23,42,.5)}`);

writeFileSync(join(root, "public/old-browsers.css"), `/* Made by .claude/skills/old-devices/build-css.mjs. Don't edit by hand. Only old browsers load this file. */\n${out.join("\n")}\n`);
console.log(`${gaps.length} gaps written`);
