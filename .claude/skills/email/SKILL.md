---
name: email
description: Use for anything about emails to parents and staff: the Gmail connection, the email queue and daily limit, notification/message/announcement emails, school announcements, email preferences and unsubscribe links.
---

# Email (Gmail API)

## When to use
Sending email from the app, the Gmail connection in Settings, school announcements (`/admin/announcements`), what
parents get by email and how they switch it off. Portal-only notifications (the bell) are the `notifications` skill.

## Where things live
- Set-up for a new environment: `docs/email-setup.md` (Google Cloud OAuth client, Vercel env vars, SQL, Connect).
- SQL: `docs/migrations/20261110_email.sql` + `20261225_email_job_fix.sql`: pg_cron runs
  `email_kick()` every 5 minutes, which calls `/api/email/send` (www address) with `greenfield_cron_secret` from Vault
  when something is waiting (never run `20261110b_email_schedule.sql`, it had the password pasted in; Vercel Cron in `vercel.json` is a daily backup).
  - `email_settings` (one row: sender, encrypted refresh token; no grants, server only), `email_preferences`
    (own row: notifications / messages / announcements, default on), `email_outbox` (server only), `announcements`.
  - Queueing is only in the database: trigger on `notifications` (parents only, one per thing per 12 h, skips
    kind `announcement`), trigger on `chat_messages` (direct: other members; class_announcements: parents of the
    class; never class_parents; one per conversation per person per 2 h; links `/admin/messages/…` for staff),
    trigger on `announcements` (portal notifications + one email per parent if `send_email`).
  - `email_claim(limit)` (skip locked, priority: 1 messages, 2 notifications, 3 announcements, 0 test),
    `email_requeue_stuck()`, `email_status()` (admins), `announcement_reach()` (admins).
- Code `src/lib/email/`: `gmail.ts` (OAuth URLs, token refresh, send; `GmailError.disconnected/limitReached`),
  `mime.ts` (multipart, encoded words, no header injection), `secret.ts` (AES-256-GCM + HMAC with EMAIL_TOKEN_KEY),
  `templates.ts` (one table layout, escaped, signed unsubscribe + one-click links), `outbox.ts` (`runOutbox`: daily
  limit `EMAIL_DAILY_LIMIT` default 450, skips messages already read via `chat_reads`, limit/expiry put the rest
  back), `preferences.ts` (signed unsubscribe).
- Routes: `/api/email/send` (Bearer CRON_SECRET), `/api/email/google/start|callback` (admins; signed state cookie;
  needs gmail.send scope and a refresh token), `/api/email/unsubscribe` (one-click POST), page `/email/unsubscribe`
  (asks to confirm, so link scanners don't unsubscribe). Settings card `src/app/admin/settings/email-section.tsx`.
- UI: parents choose on `/portal/notifications#email`; everyone's message emails in Messages → Settings; admins send
  announcements at `/admin/announcements` (admin-only in nav, middleware and RLS); portal `/portal/announcements`.

- Staff work emails each have a category and their own switch: `spending`, `exam`, `results` (reminders to sign
  results, 20261218e). Adding one means: the `email_outbox_category_check`, `email_address_for`, a column on
  `email_preferences`, and `EmailCategory`, `WHY`, `BUTTON` (templates.ts) plus `CATEGORY_LABEL`/`COLUMN`
  (preferences.ts).

## Rules
- Never put a message's text in an email (who wrote it only). Never email pupils (bell only).
- Never send outside the queue or around the daily limit; a free Gmail account allows ~500 recipients a day.
- The OAuth app must be *In production* (Testing tokens die after 7 days). Changing EMAIL_TOKEN_KEY means reconnecting.
- Every email: List-Unsubscribe + List-Unsubscribe-Post headers and a visible "Stop these emails" link.

## Pitfalls
- Found 24 Dec 2026: no email had ever been sent. The job was run with `PASTE_CRON_SECRET_HERE` still in it, and
  `greenfieldschool.ng` redirects to `www`, which drops the password. pg_cron says "succeeded" either way, because it
  only asks pg_net to call. Look at `net._http_response` (kept about 6 hours) and at how many emails are `sent`.
- Links in emails must use the www address (`SITE_URL` in `gmail.ts` makes sure, whatever NEXT_PUBLIC_SITE_URL says).
  Without www the site redirects, and a mail app's own Unsubscribe button (a POST) may not follow it.
- The header and button follow the link: `/admin/…` says staff dashboard, `/portal/…` says portal.
- Google's sign-in link needs `prompt=select_account consent`. With `consent` alone it skips the account list and uses
  whichever account the browser is signed in to (26 Dec 2026), so staff could connect their own Gmail by mistake.
- Connecting Gmail after a gap sends everything waiting. Look at the queue by category and age first, and cancel what
  is out of date (`skipped`, never deleted).
- Until 23 Nov 2026 no message email was queued: `email_from_chat_message` compared the enum `profiles.role` with a
  text array and its error handler hid the failure. Fixed in `20261123c_school_office_messages.sql`. Test triggers
  against the full schema (enums included), not stub tables.

## Expert review
Before calling the work done, answer these as an email deliverability and school communications lead (30+ years) would. Where an answer needs a decision the school hasn't made, ask.

- **Deliverability.** One consistent sender name, plain text plus HTML, no link shorteners, no spammy words, an
  unsubscribe on every email. If the school moves to its own domain, set SPF, DKIM and DMARC first.
- **Send less, send better.** Group several events into one email where you can (a daily summary beats ten single
  emails), and never email the same thing twice. Every email must be worth the reader's attention.
- **Keep headroom.** The daily Gmail limit is shared; urgent emails (approvals, safety) need priority over bulk.
  Watch failures, and tell an admin when sending stops.
- **Minimum personal data.** Say what happened and link to the portal or dashboard; never put another child's
  details, marks or health information in an email.
- **Test it** in Gmail, Outlook and a phone mail app, in light and dark mode.
- **Work emails versus family emails.** Staff work alerts are not marketing, but they still need a way to be
  switched off and turned back on.

## Verify
- `email-job-pglite-test.mjs` in this folder (23 checks: the job, the stored password, old emails; steps at its top).
- `node .claude/skills/email/pglite-test.mjs docs/migrations/20261110_email.sql` (34 checks; runs
  20261109_notifications.sql first, path set inside).
- `node --experimental-transform-types .claude/skills/email/engine-test.ts` after copying `src/lib/email/*.ts` with
  `.ts` import suffixes and a stub `service.ts` (28 checks: MIME, escaping, secrets, signed links, limit, expiry).
- Preview Settings → Email with `email_status` faked connected/not; curl `/api/email/google/start` as admin and
  check the Google URL; curl `/api/email/send` without the secret → 401.
