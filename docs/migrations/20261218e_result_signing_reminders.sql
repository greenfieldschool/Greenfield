-- Reminders to sign results (school request 18 Dec 2026: signatures on result sheets and certificates without
-- manual work). Signing stays a deliberate act (decided 18 Dec 2026): each person signs their classes on Sign results,
-- all ready classes in one press. This adds a weekday-morning email so nobody forgets:
--   * classes whose results are final and whose line (Class Teacher or Head) isn't signed yet: at most every 3 days;
--   * people who sign for a class but have no saved signature: at most once a week.
-- One email per person, listing their classes. Staff can switch these emails off with the link in each email.
-- A reminder still waiting to be sent is cancelled or corrected as soon as it goes out of date (section 6).
--
-- Run AFTER 20261218d_learner_gate_register.sql (and 20261210_result_signing.sql). Needs pg_cron, which is already on.
-- Safe to run twice.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. A new kind of email, with its own switch

alter table public.email_preferences add column if not exists results boolean not null default true;

alter table public.email_outbox drop constraint if exists email_outbox_category_check;
alter table public.email_outbox add constraint email_outbox_category_check
  check (category in ('notification', 'message', 'announcement', 'test', 'spending', 'exam', 'results'));

create or replace function public.email_address_for(p_user uuid, p_category text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select u.email
  from auth.users u
  left join public.email_preferences p on p.user_id = u.id
  where u.id = p_user
    and u.email is not null and u.email like '%@%'
    and case p_category
          when 'notification' then coalesce(p.notifications, true)
          when 'message' then coalesce(p.messages, true)
          when 'announcement' then coalesce(p.announcements, true)
          when 'spending' then coalesce(p.spending, true)
          when 'exam' then coalesce(p.exams, true)
          when 'results' then coalesce(p.results, true)
          else true
        end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. When each person was last reminded (server only)

create table if not exists public.result_signing_reminders (
  user_id uuid not null references auth.users(id) on delete cascade,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  last_sent_at timestamptz not null default now(),
  last_kind text not null check (last_kind in ('ready', 'no_signature')),
  sent_count integer not null default 1,
  primary key (user_id, academic_term_id)
);
alter table public.result_signing_reminders enable row level security;
revoke all on public.result_signing_reminders from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. The term reminders are about: the active term, else the latest one that has started.

create or replace function public.result_signing_current_term()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select id from (
    select t.id, 0 as rank, t.starts_on from public.academic_terms t where t.is_active
    union all
    select t.id, 1, t.starts_on from public.academic_terms t
    where t.starts_on is not null and t.starts_on <= (now() at time zone 'Africa/Lagos')::date
  ) x
  order by rank, starts_on desc nulls last
  limit 1;
$$;
revoke all on function public.result_signing_current_term() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. What one person should be reminded about right now (null when nothing). Used by the daily run and to check a
--    waiting email is still true before it goes out.

create or replace function public.result_signing_reminder_for(p_user uuid, p_term uuid)
returns table (kind text, subject text, heading text, body text, link text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_term_label text;
  v_ready text[];
  v_classes integer;
  v_has_sig boolean;
  n integer;
  v_list text;
begin
  if p_user is null or p_term is null then
    return;
  end if;
  select trim(concat_ws(' · ', y.name, t.name)) into v_term_label
    from public.academic_terms t left join public.academic_years y on y.id = t.academic_year_id where t.id = p_term;

  with lines as (
    select tca.class_id, 'class_teacher'::text as line
      from public.teacher_class_assignments tca where tca.teacher_id = p_user and tca.active = true
    union
    select rs.class_id, 'head'::text from public.result_signatories rs where rs.user_id = p_user
  ),
  live as (
    select l.class_id, l.line, cl.name as class_name
      from lines l
      join public.classes cl on cl.id = l.class_id and cl.active = true
     where exists (select 1 from public.profiles p where p.id = p_user and p.role::text in ('super_admin', 'admin', 'teacher'))
  )
  select array_agg(distinct lv.class_name order by lv.class_name) filter (
           where public.results_are_final(lv.class_id, p_term)
             and not exists (
               select 1 from public.result_signoffs so
               where so.class_id = lv.class_id and so.academic_term_id = p_term and so.line = lv.line and so.ended_at is null)),
         count(distinct lv.class_id)
    into v_ready, v_classes
    from live lv;

  if coalesce(v_classes, 0) = 0 then
    return;
  end if;
  v_has_sig := exists (select 1 from public.staff_signatures s where s.user_id = p_user);
  n := coalesce(array_length(v_ready, 1), 0);

  if n > 0 then
    v_list := case when n = 1 then v_ready[1] else array_to_string(v_ready[1:n - 1], ', ') || ' and ' || v_ready[n] end;
    return query select
      'ready'::text,
      case when n = 1 then 'Results ready for you to sign: ' || v_ready[1] else 'Results ready for you to sign: ' || n || ' classes' end,
      case when n = 1 then '1 class is ready for you to sign' else n || ' classes are ready for you to sign' end,
      v_list || case when n = 1 then ' has' else ' have' end || ' final results for ' || coalesce(v_term_label, 'this term') || '. '
        || 'Check the report cards, then sign them all at once on Sign results. Your signature is printed on every report card and certificate in the classes you sign.'
        || case when v_has_sig then '' else E'\n\nFirst save your signature on My profile: draw it with your finger or upload a photo. You only do this once.' end,
      case when v_has_sig then '/admin/academics/signing' else '/admin/profile#signature' end;
  elsif not v_has_sig then
    return query select
      'no_signature'::text,
      'Save your signature for report cards'::text,
      'Your signature isn''t saved yet'::text,
      'You sign results for ' || v_classes || case when v_classes = 1 then ' class' else ' classes' end
        || '. Save your signature once on My profile (draw it with your finger or upload a photo), so it can be printed on report cards and certificates when you sign them. It takes a minute.',
      '/admin/profile#signature'::text;
  end if;
end;
$$;
revoke all on function public.result_signing_reminder_for(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. The daily run (pg_cron, weekdays 7:15 am Lagos). Returns how many emails it queued.

create or replace function public.result_signing_reminders_run()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_term uuid := public.result_signing_current_term();
  u record;
  m record;
  v_sent integer := 0;
begin
  if v_term is null then
    return 0;
  end if;
  for u in
    select x.user_id, rem.last_sent_at
      from (
        select tca.teacher_id as user_id from public.teacher_class_assignments tca where tca.active = true
        union
        select rs.user_id from public.result_signatories rs
      ) x
      left join public.result_signing_reminders rem on rem.user_id = x.user_id and rem.academic_term_id = v_term
  loop
    select * into m from public.result_signing_reminder_for(u.user_id, v_term);
    if m.kind is null then
      continue;
    end if;
    -- At most every 3 days for classes ready to sign, weekly for "save your signature". An hour's slack so a run that
    -- starts a few minutes earlier than last time still counts the full gap.
    if u.last_sent_at is not null and u.last_sent_at > now() - (case when m.kind = 'ready' then interval '3 days' else interval '7 days' end) + interval '1 hour' then
      continue;
    end if;
    -- Anything older still waiting to go out is replaced by this one.
    update public.email_outbox set status = 'skipped', last_error = 'Replaced by a newer reminder'
     where user_id = u.user_id and category = 'results' and status = 'queued';
    perform public.email_enqueue(u.user_id, 'results', m.subject, m.heading, m.body, m.link, v_term, 2);
    insert into public.result_signing_reminders (user_id, academic_term_id, last_sent_at, last_kind, sent_count)
    values (u.user_id, v_term, now(), m.kind, 1)
    on conflict (user_id, academic_term_id)
    do update set last_sent_at = excluded.last_sent_at, last_kind = excluded.last_kind,
                  sent_count = public.result_signing_reminders.sent_count + 1;
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end;
$$;
revoke all on function public.result_signing_reminders_run() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Stop reminders that have gone out of date (decided 18 Dec 2026). A reminder still waiting in the email queue is
--    checked again whenever something it depends on changes: a class is signed, a signature is saved, a class teacher
--    or head changes, a class is closed, or results stop being final. If nothing is left to do it is cancelled; if
--    the list changed (one of three classes signed), it is replaced by an up-to-date one. Already sent emails can't be
--    recalled. Only people with a reminder waiting are looked at, so this costs nothing most of the time.

create or replace function public.result_signing_reminders_refresh(p_users uuid[])
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o record;
  m record;
begin
  for o in
    select e.id, e.user_id, e.ref_id, e.subject, e.body, e.link
      from public.email_outbox e
     where e.category = 'results' and e.status = 'queued' and e.user_id = any (coalesce(p_users, '{}'::uuid[]))
     for update skip locked
  loop
    select * into m from public.result_signing_reminder_for(o.user_id, o.ref_id);
    if m.kind is null then
      update public.email_outbox set status = 'skipped', last_error = 'No longer needed' where id = o.id;
    elsif m.subject is distinct from o.subject or m.body is distinct from o.body or m.link is distinct from o.link then
      update public.email_outbox set status = 'skipped', last_error = 'Replaced by a newer reminder' where id = o.id;
      perform public.email_enqueue(o.user_id, 'results', m.subject, m.heading, m.body, m.link, o.ref_id, 2);
    end if;
  end loop;
exception when others then
  -- A reminder must never stop someone signing or saving their work.
  raise warning 'result_signing_reminders_refresh failed: %', sqlerrm;
end;
$$;
revoke all on function public.result_signing_reminders_refresh(uuid[]) from public, anon, authenticated;

-- Everyone who signs a class (its class teachers and its head), for the triggers below.
create or replace function public.result_signers_of(p_class uuid)
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct u), '{}'::uuid[]) from (
    select teacher_id as u from public.teacher_class_assignments where class_id = p_class
    union
    select user_id from public.result_signatories where class_id = p_class
  ) x;
$$;
revoke all on function public.result_signers_of(uuid) from public, anon, authenticated;

create or replace function public.result_signing_reminders_on_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_users uuid[] := '{}'::uuid[];
begin
  -- Cheap exit: nothing waiting, nothing to check.
  if not exists (select 1 from public.email_outbox where category = 'results' and status = 'queued') then
    return null;
  end if;
  if tg_table_name = 'staff_signatures' then
    v_users := array[coalesce(new.user_id, old.user_id)];
  elsif tg_table_name = 'teacher_class_assignments' then
    v_users := array_remove(array[case when tg_op <> 'INSERT' then old.teacher_id end, case when tg_op <> 'DELETE' then new.teacher_id end], null);
  elsif tg_table_name = 'result_signatories' then
    v_users := array_remove(array[case when tg_op <> 'INSERT' then old.user_id end, case when tg_op <> 'DELETE' then new.user_id end], null);
  elsif tg_table_name in ('result_signoffs', 'result_sheet_locks', 'result_publications') then
    v_users := public.result_signers_of(coalesce(case when tg_op <> 'DELETE' then new.class_id end, case when tg_op <> 'INSERT' then old.class_id end));
  elsif tg_table_name = 'classes' then
    v_users := public.result_signers_of(new.id);
  end if;
  perform public.result_signing_reminders_refresh(v_users);
  return null;
exception when others then
  raise warning 'result_signing_reminders_on_change failed: %', sqlerrm;
  return null;
end;
$$;
revoke all on function public.result_signing_reminders_on_change() from public, anon, authenticated;

drop trigger if exists result_signing_reminders_on_signoff on public.result_signoffs;
create trigger result_signing_reminders_on_signoff
  after insert or update on public.result_signoffs
  for each row execute function public.result_signing_reminders_on_change();

drop trigger if exists result_signing_reminders_on_signature on public.staff_signatures;
create trigger result_signing_reminders_on_signature
  after insert or update or delete on public.staff_signatures
  for each row execute function public.result_signing_reminders_on_change();

drop trigger if exists result_signing_reminders_on_class_teacher on public.teacher_class_assignments;
create trigger result_signing_reminders_on_class_teacher
  after insert or update or delete on public.teacher_class_assignments
  for each row execute function public.result_signing_reminders_on_change();

drop trigger if exists result_signing_reminders_on_head on public.result_signatories;
create trigger result_signing_reminders_on_head
  after insert or update or delete on public.result_signatories
  for each row execute function public.result_signing_reminders_on_change();

drop trigger if exists result_signing_reminders_on_lock on public.result_sheet_locks;
create trigger result_signing_reminders_on_lock
  after insert or delete on public.result_sheet_locks
  for each row execute function public.result_signing_reminders_on_change();

drop trigger if exists result_signing_reminders_on_publication on public.result_publications;
create trigger result_signing_reminders_on_publication
  after insert or delete on public.result_publications
  for each row execute function public.result_signing_reminders_on_change();

drop trigger if exists result_signing_reminders_on_class on public.classes;
create trigger result_signing_reminders_on_class
  after update of active on public.classes
  for each row when (old.active is distinct from new.active)
  execute function public.result_signing_reminders_on_change();

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Schedule: weekdays at 7:15 am Lagos time (06:15 UTC), after the spending reminders.

create extension if not exists pg_cron;
select cron.unschedule(jobid) from cron.job where jobname = 'result-signing-reminders';
select cron.schedule('result-signing-reminders', '15 6 * * 1-5', $$ select public.result_signing_reminders_run(); $$);
