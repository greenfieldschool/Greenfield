-- The email job works again, and old waiting emails are cancelled (found 24 Dec 2026).
--
-- No email had ever been sent. The job that sends waiting emails every 5 minutes still had PASTE_CRON_SECRET_HERE
-- where its password belongs, and used the address without "www", which redirects and loses the password. The website
-- refused every call. No Gmail account is connected either, so 272 emails were waiting.
--
-- This update:
--   1. gives the job the password already kept in Supabase Vault (the same one phone notifications use) and the right
--      address. Nothing to paste, and the password is not in the job or in any function;
--   2. cancels the exam and notification emails queued before 10 Dec 2026: they are out of date, and would all go out
--      as soon as Gmail is connected. They are marked "skipped", not deleted;
--   3. checks the waiting reminders to sign results, and cancels or corrects any that are out of date.
--
-- Nothing is sent until an admin connects the school Gmail in Settings > Email.
--
-- Use this instead of 20261110b_email_schedule.sql. Run AFTER 20261111b_push_sending.sql (it stores the password) and
-- 20261218e_result_signing_reminders.sql. Nothing to replace before running. Safe to run twice.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. The job

do $$
begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'greenfield_cron_secret' and length(decrypted_secret) >= 16) then
    raise exception 'The website password (greenfield_cron_secret) is not in Supabase Vault yet. Run 20261111b_push_sending.sql first. Nothing was changed.';
  end if;
end;
$$;

-- Asks the website to send what is waiting. Does nothing when the queue is empty.
create or replace function public.email_kick()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_secret text;
begin
  if not exists (select 1 from public.email_outbox where status in ('queued', 'sending')) then
    return;
  end if;
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'greenfield_cron_secret';
  if v_secret is null then
    raise warning 'email_kick: greenfield_cron_secret is missing from Vault, so no emails are sent';
    return;
  end if;
  -- "www" matters: the address without it redirects, and the password is dropped on the way.
  perform net.http_post(
    url := 'https://www.greenfieldschool.ng/api/email/send',
    headers := jsonb_build_object('Authorization', 'Bearer ' || v_secret, 'Content-Type', 'application/json'),
    body := '{}'::jsonb,
    timeout_milliseconds := 55000
  );
end;
$$;
revoke all on function public.email_kick() from public, anon, authenticated;

select cron.unschedule(jobid) from cron.job where jobname = 'send-school-emails';
select cron.schedule('send-school-emails', '*/5 * * * *', $$ select public.email_kick(); $$);

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Old emails that no longer help anyone

update public.email_outbox
   set status = 'skipped', last_error = 'Cancelled 25 Dec 2026: too old to send'
 where status = 'queued'
   and category in ('exam', 'notification')
   and created_at < timestamptz '2026-12-10 00:00:00+01';

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Reminders to sign results: keep only the ones that are still true

select public.result_signing_reminders_refresh(
  (select array_agg(distinct user_id) from public.email_outbox where category = 'results' and status = 'queued')
);
