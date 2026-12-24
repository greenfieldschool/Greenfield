---
name: old-devices
description: Use when the site fails, looks broken or shows "Application error: a client-side exception" on an old phone, tablet or browser (such as the first iPad Air on iOS 12 at the security post), before using a new browser feature or adding a package that runs in the browser, or when deciding which devices the site supports.
---

# Old phones, tablets and browsers

## When to use
A page crashes or looks wrong on an older device, or a change uses a browser feature or a browser package newer than
Safari 12. Not for a slow site (database-performance) or a location refused at the gate (staff-attendance).

The school's security post signs staff and learners in on an iPad Air 1 (MD785LL/B). It stops at iOS 12.5. Chrome on
an iPad uses the same engine as Safari, so installing another browser doesn't help. It has no GPS (Wi-Fi location
only), so an admin can approve it as the one gate device with a wider limit (learner-gate-register skill).

## Where things live
- `src/components/old-browser-support.tsx`: a tiny check in the root layout's `<head>`. Only a browser missing something
  loads the two files below and gets `gf-old` on `<html>`. New browsers download nothing.
- `public/old-browsers.js`: missing features (screen-size listeners, sending forms from code, pointer events from
  touches, ResizeObserver, pop-ups, file names, photo opening). Plain ES5, no build step.
- `public/old-browsers.css`: made by `build-css.mjs` in this folder (space in flex rows, `inset-0`, picture frames,
  `dvh`, pop-ups). Never edit it by hand.
- `next.config.js`: `transpilePackages` lists browser packages that ship code Safari 12 can't read. Next only rewrites
  our own code unless a package is listed.
- `src/components/three/hooks.ts`: 3D needs WebGL 2; without it pages show the photo version.

## Steps
1. Build, then `node .claude/skills/old-devices/check-scripts.cjs "$PWD"`: any SYNTAX line is a script iOS 12 can't
   read. Add its package to `transpilePackages` **and raise the number in `config.cache.version`**. The one 3D file
   (`_renderer;`) is expected: devices without WebGL 2 never load it.
2. New `gap-*`, `inset-*`, `aspect-*` or screen-height class: `node .claude/skills/old-devices/build-css.mjs`.
3. New browser feature: add a fallback to `old-browsers.js` that checks first, and add the check to
   `old-browser-support.tsx`.
4. Look at it: `node .claude/skills/old-devices/old-ipad-proxy.cjs <site port> <new port> "$PWD"` serves the site with
   those features removed (temporary entries in `.claude/launch.json`). Run `__noGap()` in the page before a
   screenshot; `__errs` lists the errors.

## Rules
- Never remove or weaken a feature for new devices to suit an old one. Fallbacks load only where needed.
- Sign-in, the learner gate and staff sign-in come first: they are what the old iPad is for.
- An effect that throws takes the whole page down in React, so one missing feature means a white page.

## Pitfalls we hit
- 22 Dec 2026: every public page crashed on `matchMedia().addEventListener` (Safari 14+), and the sign-in pages crashed
  separately on code in the Supabase packages. Fixing only the home page would have left Security locked out.
- The first fix passed the proxy and still failed on the real iPad: Safari 12 hides the name `MediaQueryList`
  (`NoInterfaceObject`), so `window.MediaQueryList.prototype` found nothing to patch. Check what iOS 12 really has in
  its source: `https://raw.githubusercontent.com/WebKit/WebKit/safari-607-branch/Source/WebCore/` (the `.idl` files),
  and keep the proxy as strict as that.
- Next's saved build cache (also kept by Vercel) ignores a change to `transpilePackages` and ships the old code.
- "Has WebGL" passed on this iPad, but three.js needs WebGL 2 and crashes without it.
- The test browser's own tools report "Object.hasOwn is not a function" under the proxy. Next covers that one itself.
- `next dev` and `next start` share `.next`: starting the dev server breaks the built site's styles. Run one at a time.
- The Browser pane freezes animations while hidden: show it before judging the home page.

## Expert review
Answer as a front-end lead with 30+ years of supporting mixed school devices would:
- Which device does the job this page is for, and has the page been tried on it, not only on a simulation?
- Do new devices download or lose anything because of this fallback?
- If the fallback itself fails, can the person still sign in and record an arrival?
- Does the device still get security updates? If not, what should stay off it, and when is it replaced?

## Verify
- The checks above, then `npx tsc --noEmit -p .`, `npx next lint --dir src`, `npx next build`.
- After a deploy, someone opens the site on the real iPad: home page, staff sign-in, learner gate.
