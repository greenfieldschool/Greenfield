---
name: brand-logo
description: Use when changing the school crest/logo, its words or colours, the browser tab icon, the home-screen app icons, or where the crest appears (headers, certificates, report cards).
---

# Brand and logo (the Greenfield crest)

## When to use
Anything about the crest itself or the icons made from it. For the layout of the page it sits on, also use
ui-ux-design; for certificate/report card content, results-and-reports.

## Where things live
- The crest is **the light oak** (approved by the user for the school, 11 Dec 2026, from the draft artwork; switched
  everywhere at once, mid-term, at their request): a gold oak giving off five rays of light, a white trunk with spread
  roots rising from three gold field rows, on a green shield with a gold edge and a thin white inner line, with the
  "Knowledge is Light" ribbon. Brief and proposal: `docs/crest-brief.md`, `docs/proposals/greenfield-crest-proposal.pdf`.
  The proposal PDF is printed from the dev-only page `/design-preview/crest-proposal` (drawn from the live crest code,
  so it always matches the site). To update it: edit that page, run the dev server, then
  `"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --no-pdf-header-footer
  --run-all-compositor-stages-before-draw --virtual-time-budget=20000 --print-to-pdf=docs/proposals/greenfield-crest-proposal.pdf
  http://localhost:3005/design-preview/crest-proposal`, and read every page of the PDF (10 A4 pages; nothing may run into
  the footer).
- `src/components/ui/logo.tsx`: the one drawing, as plain SVG.
  - `CREST`: the name and motto words. The name is never inside the shield; it goes beside the crest or round the seal.
  - `SECTION_WORD` / `crestWord(section)` / `schoolName(section)`: secondary = COLLEGE, creche and primary = SCHOOL
    (`school_level` enum on `classes.level`). Only the seal and headings use it; the shield has no words.
  - `lightOak(ink, { small, bold })`: the picture (field rows, rays, crown with branches, trunk), in a 200-wide box.
  - `crestShapes({ words, ribbonId, tone, fonts, detail })`: the shield; `words` adds the ribbon. Without words it is
    the simplified mark (no branches, three rays, two rows, edge 9).
  - `sealShapes({ uid, tone, fonts, section })`: the round seal (name over the top, motto round the bottom, two stars,
    the oak on white in the middle). On white, the gold crown, rays and field rows get a thin green outline
    (`PAPER_INK.outline`, `OAK_OUTLINE` = 3 oak units): gold on white goes pale grey on a black-and-white printer and
    vanishes on a photocopy, and parents print report cards in black and white. Test any seal change with
    `filter: grayscale(1)` and `grayscale(1) contrast(5)`.
  - Components: `Crest` (shield + ribbon, `CREST_VIEWBOX`, ratio 236/168 ≈ 1.4), `Seal` (square, `SEAL_VIEWBOX`),
    `LogoMark` (`MARK_VIEWBOX`, ratio 212/168 ≈ 1.26), `Logo` (mark + "Greenfield" + subtitle), `CrestLockup` (logins).
  - `detail="merch"`: bolder shield with ribbon for small embroidery (edge 8, thicker rows/branches, longer rays,
    bigger ribbon words). `tone`: `"color"`, `"mono"` (green ink only, paper shows as white), `"reverse"` (dark
    fabric: same as colour, the seal gets a gold outer ring). `fonts: "file"` names the fonts for standalone files.
- `src/lib/crest-svg.ts` + `src/app/brand/[file]/route.ts`: print files at `/brand/<name>.svg` (`CREST_FILES`:
  `greenfield-crest*`, `greenfield-seal*`, `greenfield-college-seal*`, `greenfield-mark*`), made by a small
  JSX→SVG serializer. `docs/brand.md`: the brand sheet for printers. Keep it in step with `CREST_FILES`.
  `docs/brand-history/`: the earlier logos (the Greenfield Comprehensive Schools oval badge, where "Knowledge is
  Light" comes from) and a side-by-side of all of them; see "Earlier logos" in `docs/brand.md`.
  (The old `greenfield-college-crest*` files are gone: the shield has no name, so the college has its own seal.)
- `src/components/app-icon-art.tsx` (`IconArt`): browser tab, Apple and home-screen icons, from `crestShapes`.
- Dev-only previews: `/design-preview/logo` (every size, seals, icons, loader, a certificate, the previous crest in
  `before.tsx` for comparison); `/design-preview/logo-options` (the drafts from the three rounds).

## Which version goes where (keep to this)
| Place | Version | Motion |
|---|---|---|
| Home page intro, first visit per session (`motion/intro-curtain.tsx`) | `Crest`, large, on deep green | `gf-crest-anim`: the crest assembles itself (~1.7s), holds, curtain lifts at 2s (hero waits 2.35s, `IntroRelease` 4.15s) |
| Staff, portal and conductor logins (`admin/login/ui.tsx`, `portal/_components/portal-ui.tsx` `LoginFrame`, `conductor/login/ui.tsx`) | `CrestLockup` (crest + area name) | `gf-crest-anim` on each visit; never delays the form |
| Site header, menu drawer, portal nav, other small headers | `Logo` (`LogoMark` + "Greenfield" + subtitle) | `gf-logo-hover`: the rays of light spread a little on hover/focus |
| Admin sidebar (`AdminShell`) | `LogoMark` + text | `gf-logo-hover` |
| Site footer (`site-footer.tsx`) | `Crest` (static) beside "Greenfield / School · Lekki, Lagos" | none |
| Certificates, report cards | `Seal section={report.cls.level}` (static, prints) + `schoolName(level)` heading; certificate watermark is a faint `LogoMark` | none: printed pages never animate |
| Loading screens (`motion/crest-loader.tsx`, `(site)/loading.tsx`, `admin/loading.tsx`) | `LogoMark` shapes + a gold `SHIELD` sweep path, bar and "Loading…" | `.gf-crest-loader`: light runs round the edge, rays breathe, bar slides |
| Browser tab, home-screen icons (`app-icon-art.tsx`) | `LogoMark` shapes on green | none |
| Link previews (`app/opengraph-image.tsx`) | `LogoMark` shapes + name | none |
| Emails (`lib/email/templates.ts` header) | `/app-icon/192` PNG (Gmail can't show SVG) | none |
| Merchandise, print | files from `/brand/*.svg`, see `docs/brand.md` | — |

## Animation
- `.gf-crest-anim` in `globals.css` tells the crest's story in ~1.7s: the gold edge draws from the top centre down both
  sides (`SHIELD` starts at the top centre; `crest-draw-both` grows a dash centred on the path's start), the field
  fills and its inner line appears, the rows are ploughed left to right (`hill`, one path with `pathLength` 1), the
  trunk rises, the crown blooms with a small overshoot, the rays of light come on from the middle out (`data-ray` =
  distance from the middle ray: 0, 1, 2), then the ribbon unfurls and the motto appears. Transform, opacity and stroke
  dashes only, inside `prefers-reduced-motion: no-preference`, so reduced motion shows the finished crest at once.
  `--cd` shifts the start.
- The rays group keeps `data-part="rays"` for the nav hover (light spreads a little) and the loader (rays breathe);
  each ray has `data-ray` for the assembly. Rules for sun/words/band/star/tree stay for the `before.tsx` preview.
- Keep `data-part` / `data-ray` names stable; they are the animation's hooks. Elements with a `transform` attribute
  can't take a CSS transform, so they go on children inside the `INSET` group.
- Anything that follows the crest (the home page curtain, the hero) must wait for its last part; the curtain lifted
  at 1.75s once, before the last rays, so the finished crest was never seen.
- One big crest animation per screen at most; small marks only get the hover touch.
- Check the motion as a film strip: clone a `Crest` into a row of copies with `gf-crest-anim`, pause each copy's
  animations (`svg.getAnimations({ subtree: true })`) and set `currentTime` to 100, 250 … 1600ms. When the pane is
  hidden the animation clock stops at 0. `document.getAnimations().forEach(a => a.finish())` throws on the loader's
  infinite loops: finish only finite ones.

## Rules
- One drawing. Never paste a second copy of the crest paths into another file; import from `logo.tsx`.
- The crest carries one motto, "Knowledge is Light", on the ribbon and round the seal. "Excellence in Character &
  Academics" is the strapline for letterheads and the website, never on the crest. No founding year on the seal
  (decided Dec 2026).
- The live artwork is the in-app draft. A designer's finished version may replace it later: redraw inside `lightOak`
  / `crestShapes` / `sealShapes` so every output follows, and keep the viewBoxes or update every sized caller.
- Design for merchandise, not just screens: nothing thinner than ~1.5 units (≈1mm stitched at 75mm wide), flat spot
  colours only (no gradients, shadows or transparency), at most 3 colours (green, gold, white), and every new
  element must also work in `mono` and `reverse`. Hairlines and tiny words vanish in embroidery.
- `crestShapes` may only use plain SVG elements with string/number props, so the serializer in `crest-svg.ts` can
  write it out; if you add a new camelCase SVG attribute, add it to `DASHED` there.
- Words that must fit use `textLength` + `lengthAdjust="spacingAndGlyphs"`, so they never run into the shield edge
  whatever font loads.
- Size the crest by passing `className` with both height and width, in the drawing's ratio (crest ≈ 1.4 tall to 1
  wide, mark ≈ 1.26, seal 1); a wrong ratio leaves the drawing small inside its box. The default size is used only when no
  `className` is given, because `cn` is plain `clsx` (no tailwind-merge), so `h-10` and `h-40` together fight.

## Pitfalls we hit
- next/og (satori) can't draw React fragments inside `<svg>` ("Cannot convert a Symbol value to a string"), and
  it can't render components inside SVG either. `crestShapes` is called as a function and groups with `<g>`.
- `textPath` needs `href="#id"`; Chrome ignores the SVG2 `path` attribute. `Crest` makes the id unique with
  `useId()` so several crests can share a page. No clip paths, so no other ids are needed.
- The small mark with the ribbon was too busy at 36px; it has no ribbon and a 1.45× tree instead.

- The first redraw built the tree from overlapping circles (read as clip-art) and the sun from hairline rays (broke
  up when small). The oak is now one scalloped path and the rays are tapered wedges.
- The ribbon curve is 142 units long and the words overflowed it (and were cut off) at 13px. Ribbon words are held to
  `textLength={124}` (`spacing` on the full crest, `spacingAndGlyphs` ≤10% squeeze on merch). Measure with
  `getComputedTextLength()` in the preview after any change to the ribbon text.
- The second name line ran into its gold ornaments when letter-spaced: it uses `textLength` to stay between them.
- The whole-school crest says "GREENFIELD SCHOOL", not "College" as on the school's old certificate: Greenfield runs
  from creche to secondary, and not every pupil is in the college (decided Nov 2026). Each section's own crest uses
  `SECTION_WORD` (secondary = COLLEGE). Use the section crest only where the pupil's section is known (report cards,
  certificates, secondary merch); headers, logins, icons and the site stay on the whole-school crest.
- The second word keeps "SCHOOL"'s letter spacing (52/6 units a letter on the full crest, 68/6 on merch) and the
  gold rules and diamonds move out to fit. A word longer than ~9 letters will hit the shield edge: shorten it.

## Expert review
Before calling the work done, answer these as a brand identity designer (30+ years of crests, print and embroidery) would. Where an answer needs a decision the school hasn't made, ask.

- **The school owns the crest.** Changes to its words, colours or shapes need the school's sign-off; propose,
  don't decide.
- **Is it a good mark, not just a well-made one?** (Added Nov 2026, after the crest was called "mid": the first redraw
  passed every reproduction check but was never judged as design.) Ask:
  - *One idea.* Can you describe the picture in one short sentence? More than one symbol (sun + hill + tree + ribbon +
    stars) means nobody remembers any of them.
  - *One motto.* Two mottos on one badge compete. Pick one for the crest; the other goes on letterheads.
  - *Words outside.* Text inside the shield turns it into a label. Name and motto belong in a lockup or on a ring.
  - *Ownable.* Would it be mistaken for another school, or a known brand? Squint test and 16px test: what does it look
    like? (A fan of slits in a scalloped crown read as a seashell, the oil company's; a plain geometric G on a colour
    field is close to a well-known tech logo.)
  - *Hierarchy.* One thing the eye lands on first; nothing floating loose outside the shape.
- **The crest's motto is "Knowledge is Light"** (decided Nov 2026). "Excellence in Character & Academics" is the
  strapline for letterheads and the website; don't put both on a new crest.
- **Start from the brief.** `docs/crest-brief.md` holds the school's founding story and what the crest must say. A
  new idea for the crest must trace back to it; round 1 (A–C) was drawn without it and was generic.
- **Drafts for the school** live in `/design-preview/logo-options` (round 3: A refined, "the light oak", the user's preferred direction (Nov 2026), in `round2.tsx` `OptionARefined` and `Seal picture="A"`; round 2: D seedling and star, E roots and crown;
  round 1: A–C). The live crest doesn't change until the school chooses; then redraw the chosen one inside
  `crestShapes` so every output follows.
- **Look for unwanted readings** at every size, and ask the user what they see: a heart made of two leaves split down
  the middle read as a broken heart; leaves curving round a star read as a crescent and star (a religious symbol, to
  be avoided on a school crest in Nigeria); a tapered stem through a heart read as a blade; slits in a scalloped
  crown read as a seashell; thin branches on a disc read as coral. Fix the shape, don't explain it away.
- **One master, many outputs.** Every use (screen, favicon, home-screen icon, certificate, report card, email,
  embroidery) comes from the one drawing, with the right version for the size and background.
- **Clear space and minimum size.** Never crop, stretch, rotate, recolour outside the palette or place on a busy
  background. Below the size where words can be read, use the simplified mark.
- **Contrast and reproduction.** Check it on white, on brand green, in one colour and in black-and-white print
  (report cards are often photocopied).
- **Official documents carry the official version** and are identical every term, so a parent can tell a real
  certificate or report card from a forged one.

## Verify
- `npx tsc --noEmit -p .`, `npx next lint --dir src`.
- Dev server, open `/design-preview/logo`; check `/icon`, `/apple-icon`, `/app-icon/512`, `/app-icon/512-maskable`
  return 200 and look right (the icon routes fail with a 500 if satori can't draw something).
- Open `/brand/greenfield-crest.svg`, `/brand/greenfield-crest-merch-dark.svg` and `/brand/greenfield-college-seal.svg` directly: they must draw on their own
  (ribbon and ring words on their curves, transparent background).
