-- CBT exams after power cuts and network failures (30 Nov 2026). Run AFTER 20261127c_exam_session_code_required.sql.
-- Safe to run twice. The SQL editor may warn about "destructive operations": rules, triggers, two views and one
-- unique rule are replaced with new versions. No rows are deleted or changed, except that every existing session
-- gets the school's usual lock settings (lock after 10 seconds away, lock when cut off), which is how they work today.
--
-- Deploy the website code first, then run this file (the pages fall back quietly until it is run).
--
-- Decided by the user (30 Nov 2026):
-- 1. Moving an exam. Admins and the paper's teacher (the people who can already edit the session) can move a
--    session's date and time, also after the paper is approved and while learners are writing. Every move is logged
--    with a reason (exam_session_events) and the class is told on the portal. Learners who are writing when the move
--    closes the session are paused (locked 'rescheduled', clock stopped) and carry on with the time they had left
--    when it reopens; the conductor unlocks them. Once anyone has started, the date (and the paper) can only be
--    changed through exam_move_session(), never by editing the session.
-- 2. Lock settings per session, changed by admins only and logged: lock after N seconds away from the page (5–600,
--    or off) and lock when cut off (on or off). With the away lock off, leaving is still recorded but the clock keeps
--    running. With the cut-off lock off, a cut-off is recorded, only the time up to the last check-in counts, and the
--    learner carries on without waiting for an unlock. Each attempt keeps a copy of the settings it started under
--    (exam_attempts.lock_settings), and a change during an exam is written into every open attempt's record.
-- 3. Answers. Learners no longer write exam_attempt_answers themselves: the exam page keeps answers on the device and
--    sends them in batches through exam_save_answers(). The newest version of each answer wins (client_rev), so a late
--    or repeated batch never overwrites a newer answer, and the function never touches marks. Before this, a learner
--    could set is_correct / awarded_marks on their own answers through the API, and any staff member could change
--    any answer or mark.
-- 4. Lost answers. Admins can set an attempt aside (kept, with reason and the admin's name; the learner sits again)
--    or let a learner who submitted or ran out of time back in to finish, with extra time. Admins and the paper's
--    teacher can re-mark from the stored answers; before and after are logged. exam_attempt_health() lists what
--    each attempt saved, for the "Check for lost answers" list.
-- Also: nobody can delete attempts, answers or the exam record through the website; only admins and the paper's
-- teacher can change marks, and those changes are logged. A blank answer is never marked correct.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------------------------------------------------

alter table public.exam_test_sessions
  add column if not exists lock_away_seconds int default 10,
  add column if not exists lock_on_cutoff boolean not null default true;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'exam_test_sessions_lock_away_range') then
    alter table public.exam_test_sessions add constraint exam_test_sessions_lock_away_range
      check (lock_away_seconds is null or lock_away_seconds between 5 and 600);
  end if;
end $$;

comment on column public.exam_test_sessions.lock_away_seconds is
  'Seconds away from the exam page before the exam locks. Null = never locks for leaving (the clock keeps running).';
comment on column public.exam_test_sessions.lock_on_cutoff is
  'Lock when the page is cut off (power, network) for 45+ seconds. False = record it and carry on.';

-- secret_code is hidden by column grants (20261127b), so every new column needs its own grant.
grant select (lock_away_seconds, lock_on_cutoff) on public.exam_test_sessions to authenticated;

alter table public.exam_attempts
  add column if not exists lock_settings jsonb,
  add column if not exists set_aside_at timestamptz,
  add column if not exists set_aside_by uuid references auth.users(id) on delete set null,
  add column if not exists set_aside_by_name text,
  add column if not exists set_aside_reason text,
  add column if not exists set_aside_note text;

alter table public.exam_attempts drop constraint if exists exam_attempts_set_aside_reason_check;
alter table public.exam_attempts add constraint exam_attempts_set_aside_reason_check
  check (set_aside_reason is null or set_aside_reason in ('technical', 'answers_lost', 'wrong_paper', 'illness', 'other'));

comment on column public.exam_attempts.lock_settings is
  'Copy of the session''s lock settings when the learner started (on purpose: the conditions the exam was sat under).';

-- One current attempt per learner per session; set-aside attempts stay alongside it.
do $$
declare r record;
begin
  for r in
    select c.conname
    from pg_constraint c
    where c.conrelid = 'public.exam_attempts'::regclass and c.contype = 'u'
      and (select array_agg(a.attname::text order by a.attname)
           from unnest(c.conkey) k join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k)
          = array['session_id', 'student_id']
  loop
    execute format('alter table public.exam_attempts drop constraint %I', r.conname);
  end loop;
end $$;
create unique index if not exists exam_attempts_one_current
  on public.exam_attempts(session_id, student_id) where set_aside_at is null;

-- Unlocking after a move gets its own reason.
alter table public.exam_attempts drop constraint if exists exam_attempts_unlock_reason_check;
alter table public.exam_attempts add constraint exam_attempts_unlock_reason_check
  check (unlock_reason is null or unlock_reason in ('power_cut', 'network', 'device', 'left_page', 'rescheduled', 'other'));

alter table public.exam_attempt_answers
  add column if not exists client_rev bigint,
  add column if not exists saved_at timestamptz;

comment on column public.exam_attempt_answers.client_rev is
  'Version number from the learner''s device. A save only replaces the answer when its version is newer.';
comment on column public.exam_attempt_answers.saved_at is
  'When the learner''s latest version of this answer reached the school (marking does not change it).';

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Session history: moves and lock-setting changes
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.exam_session_events (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.exam_test_sessions(id) on delete cascade,
  action text not null check (action in ('moved', 'lock_settings')),
  detail jsonb not null default '{}'::jsonb,
  reason text,
  note text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);

create index if not exists exam_session_events_session_idx on public.exam_session_events(session_id, created_at);

alter table public.exam_session_events enable row level security;

-- Staff and conductors who can see the session see its history (the session's own read rules decide). Not learners.
drop policy if exists exam_session_events_select on public.exam_session_events;
create policy exam_session_events_select
  on public.exam_session_events
  for select
  to authenticated
  using (
    (select public.exam_viewer_kind()) in ('admin', 'teacher', 'staff', 'conductor')
    and exists (select 1 from public.exam_test_sessions s where s.id = exam_session_events.session_id)
  );

revoke all on public.exam_session_events from anon;
revoke insert, update, delete, truncate on public.exam_session_events from authenticated;
grant select on public.exam_session_events to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Reason lists (same codes and words as src/lib/exam-resilience.ts)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.exam_move_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'power_cut' then 'Power cut'
    when 'network' then 'Internet or network problem'
    when 'clash' then 'Clash with another exam or event'
    when 'not_ready' then 'Room, computers or paper not ready'
    when 'school_closed' then 'School closed or the day changed'
    when 'other' then 'Another reason'
  end;
$$;

create or replace function public.exam_set_aside_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'technical' then 'Power, network or device failure'
    when 'answers_lost' then 'Answers were lost'
    when 'wrong_paper' then 'Sat the wrong paper or session'
    when 'illness' then 'Illness or emergency during the exam'
    when 'other' then 'Another reason'
  end;
$$;

create or replace function public.exam_lock_change_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'unstable' then 'Power or network unstable'
    when 'conditions' then 'Different conditions for this sitting'
    when 'usual' then 'Back to the school''s usual rule'
    when 'other' then 'Another reason'
  end;
$$;

create or replace function public.exam_remark_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'answers_lost' then 'Checking after lost answers'
    when 'answer_key' then 'A correct answer was fixed'
    when 'manual_marking' then 'After marking written answers'
    when 'other' then 'Another reason'
  end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Marking: one function for every hand-in and re-mark
-- ---------------------------------------------------------------------------------------------------------------

-- Who may mark an attempt: admins and the paper's teacher (can_manage_test). A definite true/false.
create or replace function public.exam_can_mark_attempt(p_attempt uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select coalesce(public.can_manage_test(s.test_id), false)
    from public.exam_attempts a
    join public.exam_test_sessions s on s.id = a.session_id
    where a.id = p_attempt
  ), false);
$$;

revoke all on function public.exam_can_mark_attempt(uuid) from public, anon;
grant execute on function public.exam_can_mark_attempt(uuid) to authenticated;

-- Marks an attempt from its stored answers and the current correct answers. Objective questions (choice, true/false,
-- fill in the blank) are marked again; written answers keep the marks a teacher gave. Total = all active questions.
-- Internal: callers check permission.
create or replace function public.exam_mark_attempt(p_attempt uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_test uuid;
  v_max numeric(10,2);
  v_obt numeric(10,2);
  v_manual boolean;
  v_unmarked boolean;
begin
  select s.test_id into v_test
  from public.exam_attempts a join public.exam_test_sessions s on s.id = a.session_id
  where a.id = p_attempt;
  if v_test is null then
    return;
  end if;

  with scored as (
    select q.id as question_id, q.marks,
      case
        when q.question_type in ('mcq_single', 'true_false') then
          coalesce(btrim(ans.answer->>'value'), '') <> ''
          and lower(btrim(ans.answer->>'value')) = lower(btrim(coalesce(sol.correct_answer->>'value', '')))
        when q.question_type = 'fill_blank' then
          coalesce(btrim(ans.answer->>'value'), '') <> ''
          and regexp_replace(lower(btrim(ans.answer->>'value')), '\s+', ' ', 'g')
            = regexp_replace(lower(btrim(coalesce(sol.correct_answer->>'value', ''))), '\s+', ' ', 'g')
        else null
      end as is_correct
    from public.exam_questions q
    left join public.exam_question_solutions sol on sol.question_id = q.id
    left join public.exam_attempt_answers ans on ans.question_id = q.id and ans.attempt_id = p_attempt
    where q.test_id = v_test and q.active
  )
  update public.exam_attempt_answers a
  set is_correct = s.is_correct,
      awarded_marks = case when s.is_correct then s.marks else 0 end,
      marked_at = now()
  from scored s
  where a.attempt_id = p_attempt and a.question_id = s.question_id and s.is_correct is not null;

  select coalesce(sum(q.marks), 0),
         coalesce(sum(case
           when q.question_type in ('mcq_single', 'true_false', 'fill_blank') then case when a.is_correct then q.marks else 0 end
           else least(greatest(coalesce(a.awarded_marks, 0), 0), q.marks)
         end), 0),
         coalesce(bool_or(q.question_type not in ('mcq_single', 'true_false', 'fill_blank')), false),
         coalesce(bool_or(q.question_type not in ('mcq_single', 'true_false', 'fill_blank') and a.id is not null and a.marked_at is null), false)
  into v_max, v_obt, v_manual, v_unmarked
  from public.exam_questions q
  left join public.exam_attempt_answers a on a.question_id = q.id and a.attempt_id = p_attempt
  where q.test_id = v_test and q.active;

  update public.exam_attempts
  set max_marks = v_max,
      obtained_marks = v_obt,
      percent = case when v_max > 0 then (v_obt / v_max) * 100 else 0 end,
      graded_at = case when not v_unmarked then now() else graded_at end,
      status = case when submitted_at is null then status when not v_unmarked then 'graded' else 'submitted' end
  where id = p_attempt;
end;
$$;

revoke all on function public.exam_mark_attempt(uuid) from public, anon, authenticated;

-- The learner's own Submit (and time running out). Doesn't mark again when already handed in.
create or replace function public.submit_exam_attempt(attempt_uuid uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_requires boolean;
  v_status text;
begin
  if v_student is null then
    raise exception 'Not a student user';
  end if;
  select * into a from public.exam_attempts x where x.id = attempt_uuid and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;
  if a.set_aside_at is not null then
    raise exception 'The school set this attempt aside. Open the exam again to start a new one.';
  end if;
  if a.submitted_at is not null then
    return;
  end if;
  if a.locked_at is not null then
    raise exception 'Your exam is locked. Ask the exam supervisor to unlock it, then submit.';
  end if;
  if not public.can_student_access_session(a.session_id) then
    raise exception 'Session not accessible';
  end if;
  select s.requires_secret_code into v_requires from public.exam_test_sessions s where s.id = a.session_id;
  if coalesce(v_requires, false) and not coalesce(a.secret_code_verified, false) then
    raise exception 'Secret code not verified';
  end if;

  perform public.exam_stop_clock(a.id);
  update public.exam_attempts set submitted_at = now(), status = 'submitted', away_since = null where id = a.id;
  perform public.exam_mark_attempt(a.id);

  select x.status into v_status from public.exam_attempts x where x.id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'submit', jsonb_build_object('auto_graded', v_status = 'graded'));
end;
$$;

revoke all on function public.submit_exam_attempt(uuid) from public, anon;
grant execute on function public.submit_exam_attempt(uuid) to authenticated;

-- The school hands an attempt in (end of exam, session closed, set aside). Internal.
create or replace function public.exam_finalise_attempt(p_attempt uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.exam_attempts where id = p_attempt and submitted_at is null) then
    return;
  end if;
  -- A learner who went quiet (closed the browser, power cut) used time only up to their last check-in. Before
  -- 30 Nov 2026 the clock ran on until the school handed them in (once 39 hours for a 20-minute paper), which left
  -- nothing for "Let back in".
  perform public.exam_stop_clock(p_attempt, (
    select case when x.last_seen_at is not null and now() - x.last_seen_at > interval '45 seconds' then x.last_seen_at end
    from public.exam_attempts x where x.id = p_attempt));
  update public.exam_attempts
  set submitted_at = now(), status = 'submitted', locked_at = null, away_since = null
  where id = p_attempt;
  perform public.exam_mark_attempt(p_attempt);
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (p_attempt, 'handed_in_by_school', jsonb_build_object('reason', p_reason, 'by', auth.uid()));
end;
$$;

revoke all on function public.exam_finalise_attempt(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Starting, checking in, reopening and unlocking (set-aside attempts and lock settings)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.start_exam_attempt(session_uuid uuid, secret_code_input text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student_id uuid;
  v_attempt_id uuid;
  v_requires boolean;
  v_secret text;
begin
  v_student_id := public.current_student_id();
  if v_student_id is null then
    raise exception 'Not a student user';
  end if;

  if not public.can_student_access_session(session_uuid) then
    raise exception 'Session not accessible';
  end if;

  select s.requires_secret_code, s.secret_code
  into v_requires, v_secret
  from public.exam_test_sessions s
  where s.id = session_uuid;

  if coalesce(v_requires, false) = true then
    if secret_code_input is null or length(btrim(secret_code_input)) = 0 then
      raise exception 'Secret code required';
    end if;
    if btrim(secret_code_input) <> coalesce(v_secret, '') then
      raise exception 'Invalid secret code';
    end if;
  end if;

  -- The current attempt; one the school set aside doesn't count, so the learner starts again.
  select a.id into v_attempt_id
  from public.exam_attempts a
  where a.session_id = session_uuid
    and a.student_id = v_student_id
    and a.set_aside_at is null;

  if v_attempt_id is null then
    insert into public.exam_attempts (session_id, student_id, secret_code_verified)
    values (session_uuid, v_student_id, coalesce(v_requires, false) = false or btrim(secret_code_input) = coalesce(v_secret, ''))
    returning id into v_attempt_id;
  else
    update public.exam_attempts
      set secret_code_verified = true
    where id = v_attempt_id
      and coalesce(v_requires, false) = true
      and btrim(secret_code_input) = coalesce(v_secret, '');
  end if;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (v_attempt_id, 'start', jsonb_build_object('secret_code_required', coalesce(v_requires, false)));

  return v_attempt_id;
end;
$$;

revoke all on function public.start_exam_attempt(uuid, text) from public, anon;
grant execute on function public.start_exam_attempt(uuid, text) to authenticated;

-- A new attempt keeps a copy of the lock settings it started under.
create or replace function public.exam_attempts_copy_lock_settings()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  select jsonb_build_object('away_seconds', s.lock_away_seconds, 'lock_on_cutoff', s.lock_on_cutoff)
  into new.lock_settings
  from public.exam_test_sessions s
  where s.id = new.session_id;
  return new;
end;
$$;

drop trigger if exists exam_attempts_copy_lock_settings on public.exam_attempts;
create trigger exam_attempts_copy_lock_settings
  before insert on public.exam_attempts
  for each row execute function public.exam_attempts_copy_lock_settings();

-- The learner's page checks in (see 20261124). Now follows the session's lock settings.
create or replace function public.exam_checkin(p_attempt uuid, p_event text, p_hidden_seconds int default null)
returns table (status text, seconds_left int, locked boolean, submitted boolean, locked_reason text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_limit int;
  v_cutoff_lock boolean;
  v_away int;
  v_gap int;
  v_left int;
begin
  if v_student is null then
    raise exception 'Not a learner user';
  end if;
  if p_event is null or p_event not in ('load', 'heartbeat', 'away', 'back') then
    raise exception 'Unknown check-in';
  end if;
  select * into a from public.exam_attempts x where x.id = p_attempt and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;
  select s.lock_away_seconds, coalesce(s.lock_on_cutoff, true) into v_limit, v_cutoff_lock
  from public.exam_test_sessions s where s.id = a.session_id;

  if a.submitted_at is null and a.locked_at is null and a.set_aside_at is null
     and public.can_student_access_session(a.session_id) then
    if p_event = 'away' then
      -- With the away lock off, leaving is recorded but the clock keeps running (decided 30 Nov 2026).
      if v_limit is not null then
        perform public.exam_stop_clock(a.id);
      end if;
      update public.exam_attempts x set away_since = coalesce(x.away_since, now()), last_seen_at = now() where x.id = a.id;
      insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
      values (a.id, 'left_page', jsonb_build_object('lock_after_seconds', v_limit));

    elsif a.clock_started_at is not null and a.away_since is null and a.last_seen_at is not null
          and now() - a.last_seen_at > interval '45 seconds' then
      -- The page was cut off (power, network, browser closed). Count time only up to the last check-in.
      v_gap := floor(extract(epoch from (now() - a.last_seen_at)))::int;
      perform public.exam_stop_clock(a.id, a.last_seen_at);
      if v_cutoff_lock then
        perform public.exam_lock_internal(a.id, 'interrupted', jsonb_build_object('seconds_away', v_gap));
      else
        insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
        values (a.id, 'interrupted', jsonb_build_object('seconds_away', v_gap, 'lock_on_cutoff', false));
        update public.exam_attempts x
        set clock_started_at = now(), last_seen_at = now(),
            status = case when x.status = 'locked' then 'in_progress' else x.status end
        where x.id = a.id;
      end if;

    else
      v_away := greatest(
        coalesce(floor(extract(epoch from (now() - a.away_since)))::int, 0),
        case when p_event = 'back' then least(greatest(coalesce(p_hidden_seconds, 0), 0), 86400) else 0 end
      );
      if v_limit is not null and v_away >= v_limit then
        perform public.exam_lock_internal(a.id, 'left_page', jsonb_build_object('seconds_away', v_away, 'lock_after_seconds', v_limit));
      else
        if a.away_since is not null then
          insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
          values (a.id, 'back', jsonb_build_object('seconds_away', v_away, 'lock_after_seconds', v_limit));
        end if;
        update public.exam_attempts x
        set away_since = null,
            clock_started_at = coalesce(x.clock_started_at, now()),
            last_seen_at = now(),
            status = case when x.status = 'locked' then 'in_progress' else x.status end
        where x.id = a.id;
      end if;
    end if;

    -- Time up: hand in with the answers saved.
    select * into a from public.exam_attempts x where x.id = p_attempt;
    if a.submitted_at is null and a.locked_at is null and a.clock_started_at is not null then
      v_left := public.exam_seconds_left(a.id);
      if v_left is not null and v_left <= 0 then
        perform public.exam_stop_clock(a.id);
        insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
        values (a.id, 'time_up', '{}'::jsonb);
        perform public.submit_exam_attempt(a.id);
      end if;
    end if;
  end if;

  select * into a from public.exam_attempts x where x.id = p_attempt;
  status := a.status;
  seconds_left := greatest(public.exam_seconds_left(a.id), 0);
  locked := a.locked_at is not null;
  submitted := a.submitted_at is not null or a.set_aside_at is not null;
  locked_reason := a.locked_reason;
  return next;
end;
$$;

revoke all on function public.exam_checkin(uuid, text, int) from public, anon;
grant execute on function public.exam_checkin(uuid, text, int) to authenticated;

-- Conductors' "Let back in" (school hand-ins only, see 20261124b). Not for set-aside attempts.
create or replace function public.exam_reopen_attempt(p_attempt uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  s public.exam_test_sessions%rowtype;
  v_by_school boolean;
begin
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That learner''s exam was not found.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(a.session_id), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if a.set_aside_at is not null then
    raise exception 'This attempt was set aside, so it can''t be reopened.';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Say why the learner is being let back in.';
  end if;
  if a.submitted_at is null then
    raise exception 'This learner hasn''t been handed in.';
  end if;
  select (e.event_type = 'handed_in_by_school') into v_by_school
  from public.exam_malpractice_events e
  where e.attempt_id = a.id and e.event_type in ('handed_in_by_school', 'submit', 'time_up', 'reopened')
  order by e.created_at desc limit 1;
  if not coalesce(v_by_school, false) then
    raise exception 'This learner handed in their own answers (or their time ran out), so it can''t be reopened.';
  end if;
  select * into s from public.exam_test_sessions where id = a.session_id;
  if s.results_released_at is not null then
    raise exception 'Results for this session have been released, so it can''t be reopened.';
  end if;
  if not (s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now()) and (s.starts_at is null or s.starts_at <= now())) then
    raise exception 'The session is closed to learners. Move its end date first, then let the learner back in.';
  end if;

  update public.exam_attempts
  set submitted_at = null, graded_at = null, status = 'in_progress',
      locked_at = null, locked_reason = null, clock_started_at = null, last_seen_at = null, away_since = null
  where id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'reopened', jsonb_build_object('reason', btrim(p_reason), 'by', auth.uid()));
end;
$$;

revoke all on function public.exam_reopen_attempt(uuid, text) from public, anon;
grant execute on function public.exam_reopen_attempt(uuid, text) to authenticated;

create or replace function public.exam_unlock_attempts(
  p_session uuid,
  p_attempt uuid default null,
  p_note text default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_ids uuid[];
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if p_reason is not null and p_reason not in ('power_cut', 'network', 'device', 'left_page', 'rescheduled', 'other') then
    raise exception 'Choose why the exam is being unlocked.';
  end if;
  if p_reason = 'other' and v_note is null then
    raise exception 'Say why the exam is being unlocked.';
  end if;
  if p_reason is null and v_note is null then
    raise exception 'Choose why the exam is being unlocked.';
  end if;

  -- The clock starts again when the learner's page next checks in.
  with done as (
    update public.exam_attempts a
    set locked_at = null,
        locked_reason = null,
        status = case when a.status = 'locked' and a.submitted_at is null then 'in_progress' else a.status end,
        clock_started_at = null,
        away_since = null,
        last_seen_at = null,
        unlocked_at = now(),
        unlocked_by = auth.uid(),
        unlock_note = v_note,
        unlock_reason = p_reason
    where a.session_id = p_session
      and a.locked_at is not null
      and a.set_aside_at is null
      and (p_attempt is null or a.id = p_attempt)
    returning a.id
  )
  select coalesce(array_agg(id), '{}') into v_ids from done;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, case when p_attempt is null then 'bulk_unlock' else 'unlock' end,
         jsonb_build_object('unlock_reason', p_reason, 'unlock_note', v_note, 'unlocked_by', auth.uid())
  from unnest(v_ids) as x;

  return coalesce(array_length(v_ids, 1), 0);
end;
$$;

revoke all on function public.exam_unlock_attempts(uuid, uuid, text, text) from public, anon;
grant execute on function public.exam_unlock_attempts(uuid, uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Answers: saved in batches from the learner's device
-- ---------------------------------------------------------------------------------------------------------------

-- p_answers: [{"question_id": uuid, "answer": {"value": "..."}, "rev": 1732950000123}, ...] (at most 500).
-- Returns {"state": "ok" | "locked" | "submitted" | "closed" | "time_up", "saved": {question_id: rev, ...},
-- "rejected": [question_id, ...]}. "saved" lists the version the school now holds for each question sent, so the
-- device can tell which answers have arrived. Answers are refused (and stay on the device) while the exam is locked,
-- handed in, closed or more than a minute past its time.
create or replace function public.exam_save_answers(p_attempt uuid, p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_test uuid;
  v_requires boolean;
  v_left int;
  v_saved jsonb;
  v_rejected jsonb;
begin
  if v_student is null then
    raise exception 'Not a learner user';
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    raise exception 'Answers must be a list.';
  end if;
  if jsonb_array_length(p_answers) > 500 then
    raise exception 'Send at most 500 answers at a time.';
  end if;

  select * into a from public.exam_attempts x where x.id = p_attempt and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;
  select s.test_id, s.requires_secret_code into v_test, v_requires from public.exam_test_sessions s where s.id = a.session_id;

  if a.submitted_at is not null or a.set_aside_at is not null then
    return jsonb_build_object('state', 'submitted', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;
  if a.locked_at is not null then
    return jsonb_build_object('state', 'locked', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;
  if not public.can_student_access_session(a.session_id)
     or (coalesce(v_requires, false) and not coalesce(a.secret_code_verified, false)) then
    return jsonb_build_object('state', 'closed', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;
  v_left := public.exam_seconds_left(a.id);
  if v_left is not null and v_left < -60 then
    return jsonb_build_object('state', 'time_up', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;

  -- Parse, keep the newest version per question, and only questions on this paper.
  with raw as (
    select
      case when (e->>'question_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           then (e->>'question_id')::uuid end as question_id,
      e->>'question_id' as raw_id,
      e->'answer' as answer,
      case when (e->>'rev') ~ '^[0-9]{1,18}$' then (e->>'rev')::bigint else 0 end as rev
    from jsonb_array_elements(p_answers) e
  ), valid as (
    select distinct on (r.question_id) r.question_id, r.rev,
      case
        when r.answer is null or jsonb_typeof(r.answer) = 'null' then null
        else jsonb_build_object('value', left(coalesce(r.answer->>'value', ''), 20000))
      end as answer
    from raw r
    join public.exam_questions q on q.id = r.question_id and q.test_id = v_test and q.active
    order by r.question_id, r.rev desc
  ), up as (
    insert into public.exam_attempt_answers as t (attempt_id, question_id, answer, client_rev, saved_at)
    select p_attempt, v.question_id, v.answer, v.rev, now() from valid v
    on conflict (attempt_id, question_id) do update
      set answer = excluded.answer, client_rev = excluded.client_rev, saved_at = excluded.saved_at
      where t.client_rev is null or excluded.client_rev > t.client_rev
    returning t.question_id
  )
  select
    coalesce((select jsonb_object_agg(v.question_id::text, greatest(v.rev, coalesce(t.client_rev, 0)))
              from valid v
              left join public.exam_attempt_answers t on t.attempt_id = p_attempt and t.question_id = v.question_id), '{}'::jsonb),
    coalesce((select jsonb_agg(distinct r.raw_id) from raw r
              where r.question_id is null
                 or not exists (select 1 from public.exam_questions q where q.id = r.question_id and q.test_id = v_test and q.active)), '[]'::jsonb)
  into v_saved, v_rejected
  from (select count(*) from up) done;

  return jsonb_build_object('state', 'ok', 'saved', v_saved, 'rejected', v_rejected);
end;
$$;

revoke all on function public.exam_save_answers(uuid, jsonb) from public, anon;
grant execute on function public.exam_save_answers(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Moving an exam
-- ---------------------------------------------------------------------------------------------------------------

-- Admins and the paper's teacher. Returns how many learners were paused. p_starts_at/p_ends_at are the new times.
create or replace function public.exam_move_session(
  p_session uuid,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_reason text,
  p_note text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_closed_now boolean;
  r record;
  n int := 0;
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  select * into s from public.exam_test_sessions where id = p_session for update;
  if s.id is null then
    raise exception 'That exam session was not found.';
  end if;
  if not coalesce(public.can_schedule_test(s.test_id, s.class_id), false) then
    raise exception 'Only admins and the teacher who set this paper can move this exam.';
  end if;
  if public.exam_move_reason_label(p_reason) is null then
    raise exception 'Choose why the exam is being moved.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the exam is being moved.';
  end if;
  if p_starts_at is null or p_ends_at is null then
    raise exception 'Choose the new start and end.';
  end if;
  if p_ends_at <= p_starts_at then
    raise exception 'The end must be after the start.';
  end if;
  if p_ends_at <= now() then
    raise exception 'The new end has already passed. Choose a later time.';
  end if;
  if s.starts_at is not distinct from p_starts_at and s.ends_at is not distinct from p_ends_at then
    raise exception 'The exam already has these times.';
  end if;

  -- Learners writing now are paused if the new times close the session now; they carry on when it reopens.
  v_closed_now := p_starts_at > now();
  if v_closed_now then
    for r in
      select a.id from public.exam_attempts a
      where a.session_id = p_session and a.submitted_at is null and a.locked_at is null and a.set_aside_at is null
    loop
      perform public.exam_lock_internal(r.id, 'rescheduled',
        jsonb_build_object('moved_by', auth.uid(), 'new_start', p_starts_at, 'new_end', p_ends_at));
      n := n + 1;
    end loop;
  end if;

  perform set_config('app.exam_move', 'on', true);
  perform set_config('app.exam_move_reason', p_reason, true);
  perform set_config('app.exam_move_note', coalesce(v_note, ''), true);
  perform set_config('app.exam_move_paused', n::text, true);
  update public.exam_test_sessions set starts_at = p_starts_at, ends_at = p_ends_at where id = p_session;
  perform set_config('app.exam_move', '', true);
  perform set_config('app.exam_move_reason', '', true);
  perform set_config('app.exam_move_note', '', true);
  perform set_config('app.exam_move_paused', '', true);
  return n;
end;
$$;

revoke all on function public.exam_move_session(uuid, timestamptz, timestamptz, text, text) from public, anon;
grant execute on function public.exam_move_session(uuid, timestamptz, timestamptz, text, text) to authenticated;

-- Whether anyone has started a session (current or set-aside attempts). For the session guard.
create or replace function public.exam_session_has_attempts(p_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.exam_attempts a where a.session_id = p_session);
$$;

revoke all on function public.exam_session_has_attempts(uuid) from public, anon;
grant execute on function public.exam_session_has_attempts(uuid) to authenticated;

-- Direct changes to sessions (the session form): lock settings only through exam_set_lock_settings (admins), and
-- once anyone has started, the dates only through exam_move_session and the paper never.
-- The guard functions in this file are NOT security definer on purpose: they run as whoever made the change, so
-- current_user is 'authenticated' for a change from the website and the function owner for the school's own
-- (security definer) functions, which pass.
create or replace function public.exam_sessions_guard_changes()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if current_user not in ('authenticated', 'anon') then
    return new; -- the school's own functions
  end if;
  if tg_op = 'INSERT' then
    if not coalesce(public.is_admin(), false) then
      new.lock_away_seconds := 10;
      new.lock_on_cutoff := true;
    end if;
    return new;
  end if;
  if new.lock_away_seconds is distinct from old.lock_away_seconds or new.lock_on_cutoff is distinct from old.lock_on_cutoff then
    raise exception 'Lock settings are changed with "Lock settings" on the session page (admins only).';
  end if;
  if public.exam_session_has_attempts(old.id) then
    if new.starts_at is distinct from old.starts_at or new.ends_at is distinct from old.ends_at then
      raise exception 'Learners have started this exam, so use "Move this exam" to change its date and time, with a reason.';
    end if;
    if new.test_id is distinct from old.test_id then
      raise exception 'Learners have sat this paper in this session, so the paper can''t be changed. Create a new session for the other paper.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists exam_sessions_guard_changes on public.exam_test_sessions;
create trigger exam_sessions_guard_changes
  before insert or update on public.exam_test_sessions
  for each row execute function public.exam_sessions_guard_changes();

-- Every change of date or time is logged (from the form or a move), and the class is told when learners can see it.
create or replace function public.exam_sessions_log_dates()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_test text;
  v_body text;
  v_paused int := nullif(current_setting('app.exam_move_paused', true), '')::int;
begin
  if new.starts_at is not distinct from old.starts_at and new.ends_at is not distinct from old.ends_at then
    return null;
  end if;
  insert into public.exam_session_events (session_id, action, detail, reason, note, done_by, done_by_name)
  values (
    new.id, 'moved',
    jsonb_build_object(
      'from', jsonb_build_object('starts_at', old.starts_at, 'ends_at', old.ends_at),
      'to', jsonb_build_object('starts_at', new.starts_at, 'ends_at', new.ends_at),
      'paused', v_paused,
      'via', case when coalesce(current_setting('app.exam_move', true), '') = 'on' then 'move' else 'session_settings' end
    ),
    nullif(current_setting('app.exam_move_reason', true), ''),
    nullif(current_setting('app.exam_move_note', true), ''),
    auth.uid(),
    public.exam_actor_name()
  )
  returning id into v_id;

  if new.active and new.status = 'active' and new.class_id is not null and public.exam_test_approved(new.test_id)
     and (new.ends_at is null or new.ends_at > now()) then
    begin
      select name into v_test from public.exam_tests where id = new.test_id;
      v_body := case
        when new.starts_at is not null and new.starts_at > now() then 'It now opens ' || public.notify_when(new.starts_at) || '.'
        else 'It is open now.'
      end || case when new.ends_at is not null then ' It closes ' || public.notify_when(new.ends_at) || '.' else '' end;
      perform public.notify_class(new.class_id, 'exam_moved', 'Exam moved: ' || coalesce(v_test, 'exam'), v_body, '/portal/exams', v_id);
    exception when others then
      raise warning 'exam_moved notification failed: %', sqlerrm;
    end;
  end if;
  return null;
end;
$$;

drop trigger if exists exam_sessions_log_dates on public.exam_test_sessions;
create trigger exam_sessions_log_dates
  after update of starts_at, ends_at on public.exam_test_sessions
  for each row execute function public.exam_sessions_log_dates();

-- ---------------------------------------------------------------------------------------------------------------
-- 8. Lock settings (admins)
-- ---------------------------------------------------------------------------------------------------------------

-- p_away_seconds: 5–600, or null = never lock for leaving the page. Returns how many open attempts it applies to.
create or replace function public.exam_set_lock_settings(
  p_session uuid,
  p_away_seconds int,
  p_lock_on_cutoff boolean,
  p_reason text,
  p_note text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_from jsonb;
  v_to jsonb;
  v_ids uuid[];
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change an exam''s lock settings.';
  end if;
  select * into s from public.exam_test_sessions where id = p_session for update;
  if s.id is null then
    raise exception 'That exam session was not found.';
  end if;
  if p_away_seconds is not null and p_away_seconds not between 5 and 600 then
    raise exception 'Choose between 5 seconds and 10 minutes, or Off.';
  end if;
  if p_lock_on_cutoff is null then
    raise exception 'Choose whether a cut-off locks the exam.';
  end if;
  if public.exam_lock_change_reason_label(p_reason) is null then
    raise exception 'Choose why the lock settings are changing.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the lock settings are changing.';
  end if;
  if s.lock_away_seconds is not distinct from p_away_seconds and s.lock_on_cutoff is not distinct from p_lock_on_cutoff then
    raise exception 'These are already the lock settings.';
  end if;

  v_from := jsonb_build_object('away_seconds', s.lock_away_seconds, 'lock_on_cutoff', s.lock_on_cutoff);
  v_to := jsonb_build_object('away_seconds', p_away_seconds, 'lock_on_cutoff', p_lock_on_cutoff);
  update public.exam_test_sessions set lock_away_seconds = p_away_seconds, lock_on_cutoff = p_lock_on_cutoff where id = p_session;

  select coalesce(array_agg(a.id), '{}') into v_ids
  from public.exam_attempts a
  where a.session_id = p_session and a.submitted_at is null and a.set_aside_at is null;

  insert into public.exam_session_events (session_id, action, detail, reason, note, done_by, done_by_name)
  values (p_session, 'lock_settings', jsonb_build_object('from', v_from, 'to', v_to, 'open_attempts', cardinality(v_ids)),
          p_reason, v_note, auth.uid(), public.exam_actor_name());

  -- Each learner writing now has the change in their own record.
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, 'lock_settings_changed',
         jsonb_build_object('from', v_from, 'to', v_to, 'reason', p_reason, 'by', auth.uid(), 'by_name', public.exam_actor_name())
  from unnest(v_ids) x;

  return cardinality(v_ids);
end;
$$;

revoke all on function public.exam_set_lock_settings(uuid, int, boolean, text, text) from public, anon;
grant execute on function public.exam_set_lock_settings(uuid, int, boolean, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 9. Set aside, let back in, re-mark
-- ---------------------------------------------------------------------------------------------------------------

-- Admins. The attempt is handed in (if still open) and marked, then kept on record with the reason and the admin's
-- name, and hidden from every list. The learner can start again while the session is open.
create or replace function public.exam_set_aside_attempt(p_attempt uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can set an attempt aside.';
  end if;
  if public.exam_set_aside_reason_label(p_reason) is null then
    raise exception 'Choose why the attempt is being set aside.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the attempt is being set aside.';
  end if;
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That attempt was not found.';
  end if;
  if a.set_aside_at is not null then
    raise exception 'This attempt is already set aside.';
  end if;

  perform public.exam_finalise_attempt(a.id, 'set_aside');
  select * into a from public.exam_attempts where id = p_attempt;
  update public.exam_attempts
  set set_aside_at = now(), set_aside_by = auth.uid(), set_aside_by_name = public.exam_actor_name(),
      set_aside_reason = p_reason, set_aside_note = v_note
  where id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'set_aside', jsonb_build_object(
    'reason', p_reason, 'reason_label', public.exam_set_aside_reason_label(p_reason), 'note', v_note,
    'by', auth.uid(), 'by_name', public.exam_actor_name(),
    'obtained_marks', a.obtained_marks, 'max_marks', a.max_marks));
end;
$$;

revoke all on function public.exam_set_aside_attempt(uuid, text, text) from public, anon;
grant execute on function public.exam_set_aside_attempt(uuid, text, text) to authenticated;

-- Admins: a learner who handed in (themselves, by time, or by the school) continues their own attempt with the
-- answers the school holds, plus p_minutes extra (0–120; needed when no time is left). Session must be open now and
-- results not released.
create or replace function public.exam_let_back_in(p_attempt uuid, p_reason text, p_note text default null, p_minutes int default 0)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_left int;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can let a learner back in after they handed in.';
  end if;
  if public.exam_set_aside_reason_label(p_reason) is null then
    raise exception 'Choose why the learner is being let back in.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the learner is being let back in.';
  end if;
  if coalesce(p_minutes, 0) not between 0 and 120 then
    raise exception 'Give between 0 and 120 extra minutes.';
  end if;
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That attempt was not found.';
  end if;
  if a.set_aside_at is not null then
    raise exception 'This attempt was set aside, so it can''t be reopened.';
  end if;
  if a.submitted_at is null then
    raise exception 'This learner hasn''t handed in yet. Unlock them or add time in the exam room instead.';
  end if;
  select * into s from public.exam_test_sessions where id = a.session_id;
  if s.results_released_at is not null then
    raise exception 'Results for this session have been released. Unrelease them first, then let the learner back in.';
  end if;
  if not (s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now()) and (s.starts_at is null or s.starts_at <= now())) then
    raise exception 'The session is closed to learners. Move the exam to a time that includes now, then let the learner back in.';
  end if;
  -- Time left now. With none left (time ran out, or an older hand-in counted time after the learner went quiet),
  -- the extra minutes are all they get: their used time is set to the limit first, and the old figure is logged.
  v_left := public.exam_seconds_left(a.id);
  if v_left is not null and v_left <= 0 and coalesce(p_minutes, 0) = 0 then
    raise exception 'This learner has no time left. Give them some extra minutes.';
  end if;
  if a.extra_seconds + coalesce(p_minutes, 0) * 60 > 7200 then
    raise exception 'A learner can have at most 2 hours of extra time in all.';
  end if;

  update public.exam_attempts x
  set submitted_at = null, graded_at = null, status = 'in_progress',
      locked_at = null, locked_reason = null, clock_started_at = null, last_seen_at = null, away_since = null,
      used_seconds = case when v_left is not null and v_left < 0 then x.used_seconds + v_left else x.used_seconds end,
      extra_seconds = x.extra_seconds + coalesce(p_minutes, 0) * 60
  where x.id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'reopened', jsonb_build_object(
    'reason', p_reason, 'reason_label', public.exam_set_aside_reason_label(p_reason), 'note', v_note,
    'minutes', coalesce(p_minutes, 0), 'by', auth.uid(), 'by_name', public.exam_actor_name(), 'by_admin', true,
    'seconds_left_before', v_left, 'used_seconds_before', a.used_seconds,
    'obtained_marks', a.obtained_marks, 'max_marks', a.max_marks));
end;
$$;

revoke all on function public.exam_let_back_in(uuid, text, text, int) from public, anon;
grant execute on function public.exam_let_back_in(uuid, text, text, int) to authenticated;

-- Admins and the paper's teacher: mark handed-in attempts again from their stored answers. p_attempts null = every
-- handed-in attempt in the session. Once results are released, admins only. Returns before and after per attempt.
create or replace function public.exam_remark_attempts(p_session uuid, p_attempts uuid[], p_reason text, p_note text default null)
returns table (attempt_id uuid, old_obtained numeric, new_obtained numeric, old_max numeric, new_max numeric)
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  r record;
  v_new record;
begin
  select * into s from public.exam_test_sessions where id = p_session;
  if s.id is null then
    raise exception 'That exam session was not found.';
  end if;
  if not coalesce(public.can_manage_test(s.test_id), false) then
    raise exception 'Only admins and the teacher who set this paper can re-mark it.';
  end if;
  if s.results_released_at is not null and not coalesce(public.is_admin(), false) then
    raise exception 'Results for this session have been released, so only an admin can re-mark it.';
  end if;
  if public.exam_remark_reason_label(p_reason) is null then
    raise exception 'Choose why the answers are being marked again.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the answers are being marked again.';
  end if;
  if p_attempts is not null and cardinality(p_attempts) = 0 then
    raise exception 'Choose the learners to re-mark, or everyone.';
  end if;

  for r in
    select a.id, a.obtained_marks, a.max_marks
    from public.exam_attempts a
    where a.session_id = p_session and a.submitted_at is not null and a.set_aside_at is null
      and (p_attempts is null or a.id = any(p_attempts))
    order by a.id
    for update
  loop
    perform public.exam_mark_attempt(r.id);
    select x.obtained_marks, x.max_marks into v_new from public.exam_attempts x where x.id = r.id;
    insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
    values (r.id, 'remarked', jsonb_build_object(
      'reason', p_reason, 'reason_label', public.exam_remark_reason_label(p_reason), 'note', v_note,
      'by', auth.uid(), 'by_name', public.exam_actor_name(),
      'from', jsonb_build_object('obtained_marks', r.obtained_marks, 'max_marks', r.max_marks),
      'to', jsonb_build_object('obtained_marks', v_new.obtained_marks, 'max_marks', v_new.max_marks)));
    attempt_id := r.id;
    old_obtained := r.obtained_marks;
    new_obtained := v_new.obtained_marks;
    old_max := r.max_marks;
    new_max := v_new.max_marks;
    return next;
  end loop;
end;
$$;

revoke all on function public.exam_remark_attempts(uuid, uuid[], text, text) from public, anon;
grant execute on function public.exam_remark_attempts(uuid, uuid[], text, text) to authenticated;

-- What each attempt saved, for "Check for lost answers" (admins and the paper's teacher).
create or replace function public.exam_attempt_health(p_session uuid)
returns table (
  attempt_id uuid,
  questions int,
  answered int,
  on_other_paper int,
  last_answer_at timestamptz,
  last_seen_at timestamptz,
  submitted_at timestamptz,
  used_seconds int,
  duration_minutes int,
  cut_offs int,
  away_locks int,
  handed_in_how text,
  looks_short boolean
)
language sql
stable
security definer
set search_path = public
as $$
  with s as (
    select s.id, s.test_id, t.duration_minutes
    from public.exam_test_sessions s join public.exam_tests t on t.id = s.test_id
    where s.id = p_session and coalesce(public.can_manage_test(s.test_id), false)
  ), q as (
    select count(*)::int as n from public.exam_questions where test_id = (select test_id from s) and active
  )
  select a.id, q.n, coalesce(ans.answered, 0), coalesce(ans.other, 0), ans.last_at, a.last_seen_at, a.submitted_at,
         a.used_seconds, s.duration_minutes, coalesce(ev.cut_offs, 0), coalesce(ev.away_locks, 0), ev.how,
         (a.submitted_at is not null and q.n > 0 and coalesce(ans.answered, 0) * 2 < q.n)
  from s
  cross join q
  join public.exam_attempts a on a.session_id = s.id and a.set_aside_at is null
  left join lateral (
    select count(*) filter (where qq.test_id = s.test_id and qq.active and coalesce(btrim(x.answer->>'value'), '') <> '')::int as answered,
           count(*) filter (where qq.test_id is distinct from s.test_id)::int as other,
           max(coalesce(x.saved_at, x.created_at)) as last_at
    from public.exam_attempt_answers x
    left join public.exam_questions qq on qq.id = x.question_id
    where x.attempt_id = a.id
  ) ans on true
  left join lateral (
    select count(*) filter (where (e.event_type = 'lock' and e.event_data->>'reason' = 'interrupted') or e.event_type = 'interrupted')::int as cut_offs,
           count(*) filter (where e.event_type = 'lock' and e.event_data->>'reason' = 'left_page')::int as away_locks,
           (array_agg(e.event_type order by e.created_at desc)
              filter (where e.event_type in ('submit', 'time_up', 'handed_in_by_school', 'reopened')))[1] as how
    from public.exam_malpractice_events e
    where e.attempt_id = a.id
  ) ev on true;
$$;

revoke all on function public.exam_attempt_health(uuid) from public, anon;
grant execute on function public.exam_attempt_health(uuid) to authenticated;

-- Attempts set aside in a session, with names (staff, and the room's conductors).
create or replace function public.exam_set_aside_list(p_session uuid)
returns table (
  attempt_id uuid,
  first_name text,
  last_name text,
  admission_number text,
  obtained_marks numeric,
  max_marks numeric,
  started_at timestamptz,
  submitted_at timestamptz,
  set_aside_at timestamptz,
  set_aside_by_name text,
  set_aside_reason text,
  set_aside_note text
)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, st.first_name, st.last_name, st.admission_number, a.obtained_marks, a.max_marks, a.started_at,
         a.submitted_at, a.set_aside_at, a.set_aside_by_name, a.set_aside_reason, a.set_aside_note
  from public.exam_attempts a
  join public.students st on st.id = a.student_id
  where a.session_id = p_session and a.set_aside_at is not null
    and coalesce(public.can_see_exam_session(p_session), false)
  order by a.set_aside_at desc;
$$;

revoke all on function public.exam_set_aside_list(uuid) from public, anon;
grant execute on function public.exam_set_aside_list(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 10. Who can read and change attempts, answers and the exam record
-- ---------------------------------------------------------------------------------------------------------------

-- Attempts: staff read (not set-aside ones: those come from exam_set_aside_list); admins and the paper's teacher
-- change marks only; everything else goes through the functions above. No inserts or deletes from the website.
drop policy if exists exam_attempts_staff_all on public.exam_attempts;
drop policy if exists exam_attempts_staff_select on public.exam_attempts;
drop policy if exists exam_attempts_marker_update on public.exam_attempts;
drop policy if exists exam_attempts_student_own on public.exam_attempts;
drop policy if exists exam_attempts_conductor_select on public.exam_attempts;

create policy exam_attempts_staff_select
  on public.exam_attempts for select to authenticated
  using (set_aside_at is null and coalesce(public.is_staff(), false));

create policy exam_attempts_marker_update
  on public.exam_attempts for update to authenticated
  using (set_aside_at is null and coalesce(public.exam_can_mark_attempt(id), false))
  with check (set_aside_at is null and coalesce(public.exam_can_mark_attempt(id), false));

create policy exam_attempts_student_own
  on public.exam_attempts for select to authenticated
  using (
    set_aside_at is null
    and exists (select 1 from public.student_user_links sul where sul.user_id = auth.uid() and sul.student_id = exam_attempts.student_id)
  );

create policy exam_attempts_conductor_select
  on public.exam_attempts for select to authenticated
  using (set_aside_at is null and coalesce(public.can_conduct_session(session_id), false));

revoke insert, delete, truncate on public.exam_attempts from anon, authenticated;

-- Answers: learners read their own (saving goes through exam_save_answers); staff read; admins and the paper's
-- teacher change marks and feedback only.
drop policy if exists exam_attempt_answers_staff_all on public.exam_attempt_answers;
drop policy if exists exam_attempt_answers_staff_select on public.exam_attempt_answers;
drop policy if exists exam_attempt_answers_marker_update on public.exam_attempt_answers;
drop policy if exists exam_attempt_answers_student_own on public.exam_attempt_answers;

create policy exam_attempt_answers_staff_select
  on public.exam_attempt_answers for select to authenticated
  using (coalesce(public.is_staff(), false));

create policy exam_attempt_answers_marker_update
  on public.exam_attempt_answers for update to authenticated
  using (coalesce(public.exam_can_mark_attempt(attempt_id), false))
  with check (coalesce(public.exam_can_mark_attempt(attempt_id), false));

revoke insert, delete, truncate on public.exam_attempt_answers from anon, authenticated;

-- The exam record (locks, unlocks, extra time, hand-ins, set-asides, re-marks): written only by the functions.
drop policy if exists exam_malpractice_staff_all on public.exam_malpractice_events;
drop policy if exists exam_malpractice_staff_select on public.exam_malpractice_events;
create policy exam_malpractice_staff_select
  on public.exam_malpractice_events for select to authenticated
  using (coalesce(public.is_staff(), false));

revoke insert, update, delete, truncate on public.exam_malpractice_events from anon, authenticated;

-- Marks changed directly (the marking pages) are checked and logged. Only marks may change that way.
-- The checks run as the person making the change (not security definer, see exam_sessions_guard_changes) and set a
-- flag; the logging trigger (security definer, after the change) writes the record and clears the flag.
create or replace function public.exam_attempts_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_allowed text[] := array['obtained_marks', 'max_marks', 'percent', 'status', 'graded_at', 'updated_at'];
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if (to_jsonb(new) - v_allowed) is distinct from (to_jsonb(old) - v_allowed) then
    raise exception 'Only marks can be changed here. Use the exam room or the admin tools for anything else.';
  end if;
  if new.status is distinct from old.status and (new.status not in ('submitted', 'graded') or old.submitted_at is null) then
    raise exception 'Only a handed-in exam can be marked.';
  end if;
  if new.obtained_marks is distinct from old.obtained_marks or new.max_marks is distinct from old.max_marks then
    if new.obtained_marks < 0 or new.max_marks < 0 or new.obtained_marks > new.max_marks then
      raise exception 'Marks must be 0 or more, and not more than the total.';
    end if;
    perform set_config('app.exam_marks_edit', 'on', true);
  end if;
  return new;
end;
$$;

drop trigger if exists exam_attempts_guard on public.exam_attempts;
create trigger exam_attempts_guard
  before update on public.exam_attempts
  for each row execute function public.exam_attempts_guard();

create or replace function public.exam_attempts_log_marks()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('app.exam_marks_edit', true), '') <> 'on' then
    return null;
  end if;
  perform set_config('app.exam_marks_edit', '', true);
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (new.id, 'marks_edited', jsonb_build_object(
    'from', jsonb_build_object('obtained_marks', old.obtained_marks, 'max_marks', old.max_marks),
    'to', jsonb_build_object('obtained_marks', new.obtained_marks, 'max_marks', new.max_marks),
    'by', auth.uid(), 'by_name', public.exam_actor_name()));
  return null;
end;
$$;

drop trigger if exists exam_attempts_log_marks on public.exam_attempts;
create trigger exam_attempts_log_marks
  after update on public.exam_attempts
  for each row execute function public.exam_attempts_log_marks();

create or replace function public.exam_answers_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_allowed text[] := array['awarded_marks', 'feedback', 'marked_at', 'marked_by', 'updated_at'];
  v_max numeric;
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if tg_op <> 'UPDATE' then
    raise exception 'Answers are saved from the exam page.';
  end if;
  if (to_jsonb(new) - v_allowed) is distinct from (to_jsonb(old) - v_allowed) then
    raise exception 'Only the marks and feedback on an answer can be changed.';
  end if;
  select q.marks into v_max from public.exam_questions q where q.id = new.question_id;
  if new.awarded_marks < 0 or (v_max is not null and new.awarded_marks > v_max) then
    raise exception 'Give between 0 and % marks for this answer.', coalesce(v_max, 0);
  end if;
  new.marked_by := auth.uid();
  new.marked_at := coalesce(new.marked_at, now());
  if new.awarded_marks is distinct from old.awarded_marks then
    perform set_config('app.exam_answer_marked', 'on', true);
  end if;
  return new;
end;
$$;

drop trigger if exists exam_answers_guard on public.exam_attempt_answers;
create trigger exam_answers_guard
  before insert or update on public.exam_attempt_answers
  for each row execute function public.exam_answers_guard();

create or replace function public.exam_answers_log_marks()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('app.exam_answer_marked', true), '') <> 'on' then
    return null;
  end if;
  perform set_config('app.exam_answer_marked', '', true);
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (new.attempt_id, 'answer_marked', jsonb_build_object(
    'question_id', new.question_id, 'from', old.awarded_marks, 'to', new.awarded_marks,
    'by', auth.uid(), 'by_name', public.exam_actor_name()));
  return null;
end;
$$;

drop trigger if exists exam_answers_log_marks on public.exam_attempt_answers;
create trigger exam_answers_log_marks
  after update on public.exam_attempt_answers
  for each row execute function public.exam_answers_log_marks();

-- ---------------------------------------------------------------------------------------------------------------
-- 11. Staff exam views leave set-aside attempts out (same columns as 20261123_view_row_checks)
-- ---------------------------------------------------------------------------------------------------------------

create or replace view public.exam_attempt_list_v as
select
  a.id as attempt_id,
  a.session_id,
  a.student_id,
  st.admission_number,
  st.first_name,
  st.last_name,
  a.obtained_marks,
  a.max_marks,
  a.percent,
  a.status,
  a.locked_at,
  a.lock_count,
  a.started_at,
  a.submitted_at
from public.exam_attempts a
join public.students st on st.id = a.student_id
where a.set_aside_at is null
  and public.can_see_exam_session(a.session_id);

create or replace view public.exam_session_summary_v as
select
  s.id as session_id,
  s.test_id,
  t.name as test_name,
  t.subject_id,
  sub.name as subject_name,
  s.class_id,
  c.level as class_level,
  c.name as class_name,
  s.starts_at,
  s.ends_at,
  s.status,
  count(a.id) filter (where a.submitted_at is not null) as completions,
  count(a.id) filter (where a.submitted_at is null) as pending,
  count(a.id) filter (where a.locked_at is not null) as locked,
  coalesce(avg(a.percent), 0) as average_percent,
  coalesce(max(a.percent), 0) as highest_percent,
  coalesce(min(a.percent), 0) as lowest_percent
from public.exam_test_sessions s
join public.exam_tests t on t.id = s.test_id
left join public.subjects sub on sub.id = t.subject_id
left join public.classes c on c.id = s.class_id
left join public.exam_attempts a on a.session_id = s.id and a.set_aside_at is null
where public.can_see_exam_session(s.id)
group by s.id, s.test_id, t.name, t.subject_id, sub.name, s.class_id, c.level, c.name, s.starts_at, s.ends_at, s.status;

revoke all on public.exam_attempt_list_v from anon, authenticated;
revoke all on public.exam_session_summary_v from anon, authenticated;
grant select on public.exam_attempt_list_v to authenticated;
grant select on public.exam_session_summary_v to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- How many attempts look affected by lost answers: docs/checks/2026-11-30_cbt_lost_answers.sql (read only; works
-- before and after this file).
-- ---------------------------------------------------------------------------------------------------------------
