---
name: admin-portal-page
description: Use when building or changing a page, form, nav item or server action in the staff dashboard (/admin) or parent/student portal (/portal).
---

# Admin and portal pages

## Where things live
- Pages: `src/app/admin/**/page.tsx`, `src/app/portal/**/page.tsx` (server components).
- Nav: `src/app/admin/AdminShell.tsx` (`NAV` groups, `adminOnly`, `chatOnly`, `SEGMENT_LABELS`),
  `src/app/portal/PortalShell.tsx` (`parentNav` / `studentNav`; `tab: true` = mobile bottom bar, max 4 + More).
- Access rules: `src/lib/route-access.ts` (`decideAccess`, `adminOnlyPrefixes`, `safeRedirect`), enforced by
  `src/middleware.ts`. It must stay in `src/`: with a src directory, a root-level `middleware.ts` is silently ignored
  (ours was, for months).
- Design system: `src/components/ui/*` and `gf-*` classes (see CLAUDE.md). Icons: `lucide-react`.
- Shared form pieces: `SubmitButton` (supports `variant`, `size`, `formAction`), `ConfirmSubmitButton`,
  `ConfirmActionButton` (confirm + `formAction`), `UrlToast`.
- Teacher scoping: `getTeacherAccess(supabase)` → `classes`, `classTeacherClassIds`, `subjectsByClass`; `canTeach()`.

## Steps
1. Server component page; read `searchParams` as a Promise (`const sp = (await searchParams) ?? {}`).
2. Server actions **at module level** with `"use server"`, reading everything from `FormData` (hidden inputs for
   ids). After writing: `revalidatePath(...)`, then `redirect(\`${path}?toast=${encodeURIComponent(msg)}&toast_type=success|error\`)`.
   A `back()`/`xxxBack()` helper typed `never` keeps this tidy.
3. Saving grids (scores, ratings, comments): send `orig:<key>` hidden inputs and only write cells that changed.
   This stops a stale tab from overwriting someone else's work.
4. Use the design system: `PageHeader` → `Card`s; `EmptyState` for empty lists; `Alert` for warnings;
   `Badge` for status. Tables: `gf-table-wrap` + `gf-table`.
5. Access: hide UI by role, but rely on RLS. New admin-only page → add to `adminOnlyPrefixes` in `src/lib/route-access.ts` and `adminOnly` in nav.
6. New route segment → add a label to `SEGMENT_LABELS`.
7. Update the Learn Centre guide for the workflow (`src/app/admin/learn/page.tsx`). Give the guide an `id` from
   `LEARN` in `src/lib/learn-guides.ts` (add one if new) and pass `learn={LEARN.x}` to the page's `PageHeader`; it
   shows a "How this works" link to `/admin/learn#<id>`, and the guide is highlighted when opened that way.
   Every guide has `page` (the page it's about, linked from the card) and `adminOnly` when teachers can't open it.
   Portal pages: add the answer to `src/app/portal/help/page.tsx` (id from `HELP` in `src/lib/portal-help.ts`, shown
   only to its audience) and pass `help={HELP.x}` to `PortalPageHeader`. Shared chat screens link both ways.

## Rules
- Never capture a function, a helper declared in the component, or a method like `rows.find` inside an inline
  `"use server"` action. It builds fine and crashes in production. Plain data is fine; module level is best.
- Never trust ids from the form for permissions; the database checks (RLS / security definer functions).
- Text for staff and parents: plain words, no jargon. Confirm destructive actions (`ConfirmSubmitButton`).
- Mobile first: check at 375px. Portal pages sit above a fixed bottom tab bar. In the portal, lists are rows, not wide
  tables (see the ui-ux-design skill, step 8), and a list or card grid gets `gf-stagger` so its items arrive one
  after another. Each portal and public page eases in through its `template.tsx`.
- Printing: shells hide themselves with `print:hidden`; printable cards use `.gf-report-card` (see globals.css).

## Pitfalls we hit
- Portal had no `ToastProvider`, so `UrlToast` crashed every portal page that used it. Both layouts now have it.
- `ConfirmSubmitButton` has no `formAction`; use `ConfirmActionButton` for multi-action forms.
- Supabase upsert with rows that have different keys fills missing columns with NULL; batch rows by shape.
- Pages render nothing locally without `.env.local`, and `next build` marks them static. That's expected.
- **The database ran at 97% CPU on 30 Nov 2026** and sign-in failed with Vercel's `504 MIDDLEWARE_INVOCATION_TIMEOUT`.
  `pg_stat_statements` showed why: Exams → Tests read every question in the school on each visit just to count the
  ~15 papers on screen (38% of all database time), the staff dashboard's counts ran on every sign-in, and the exam
  room re-rendered every 10 seconds per open tab. Fixed: count only for the rows shown, exam room every 30 s,
  `src/middleware.ts` skips the exam page's background calls and shows a plain "busy" page after 10 s. Rules:
  never load a whole table to summarise one page; anything that refreshes itself (`LiveRefresh`) costs a full page
  render per open tab per tick, so 30 s or more; keep the middleware to the sign-in check. To find the cause next
  time, run in the SQL editor: `select calls, round(total_exec_time::numeric/1000) as total_seconds, left(query,300)
  from extensions.pg_stat_statements order by total_exec_time desc limit 20;`

## Expert review
Before calling the work done, answer these as a senior web engineer (30+ years building data-heavy business systems) would. Where an answer needs a decision the school hasn't made, ask.

- **One job per page.** Name the role and the job the page does. The first screen shows that job's next action; the
  rest is one click away (ui-ux-design does the screen; this skill makes it hold up).
- **Server actions are the real API.** Validate every field on the server, never trust ids or amounts from the form,
  and let the database decide permission. A double click, a refresh after posting or the back button must not save
  twice: redirect after every post, and make writes safe to repeat (unique keys, "already done" checks).
- **Every failure has a screen.** Database down, slow, a refused write (RLS returns no rows and no error), a missing
  table after a deploy without its migration: each shows a plain `Alert` with what to do, never a blank page or a
  raw error.
- **Reads scale.** Select only the columns shown, limit lists, use `fetchAllRows()` for reports, and never query
  inside a loop over rows. Ask what the page looks like with 1,500 pupils and three years of records.
- **The URL is the state.** Filters, tabs and the chosen child live in the search params, so a link can be shared,
  printed or opened again, and Back works.
- **Leave it consistent.** Reuse the design system and existing helpers; update nav, breadcrumbs, middleware
  prefixes, RLS and the Learn Centre or portal help in the same change.

## Verify
```bash
npx tsc --noEmit -p . && npx next lint --dir src && npx next build
```
UI preview without a database: copy `src/components`, `src/lib`, the route folder, `globals.css` and the
tailwind/ts configs into a scratchpad app with `node_modules` symlinked, replace `src/lib/supabase/server.ts`
with a fake client (`auth.getUser`, `from(table)` chain with `eq/select/order/limit/maybeSingle/then`, `rpc(name)`)
returning sample rows (add `contains`/`or`/`not` when the page uses them; make the user client return nothing for
tables RLS hides from that role, and replace `service.ts` too when the page reads with the service key), wrap the root layout in `ToastProvider`, run `npx next dev -p 39xx`, and screenshot with the
built-in browser at desktop and mobile (`resize_window` preset `mobile`). Reset the viewport and stop the server after.
