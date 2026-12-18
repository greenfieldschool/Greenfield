-- Learner gate register: learners signed in and out at the security post (school request, 18 Dec 2026).
--
-- How it works (with the improvements agreed on 18 Dec 2026):
-- * Run by Security accounts (and admins) on the gate device, not by a shared Administrator login. Only admins see
--   the records; teachers, parents and learners see nothing.
-- * The guard types the last 3 digits of the admission number (123, GRE123 or the whole number). The screen shows
--   the learner's name, class and photo to confirm; if two learners share the digits, the guard picks one.
-- * Only inside the school compound, from a sharp location reading (school_place_checked, 20261218b).
-- * Times follow the school policy and are settings: sign-in opens 6:15 am; after 7:45 am is late; after 8:00 am
--   (gate closed) still allowed with a reason. Leaving before the section's closing time (creche 2:00 pm, primary
--   and secondary 3:00 pm, every section 1:00 pm on Friday) is "left early" and needs a reason. Nothing is refused
--   for being outside a window except signing in before the register opens: a late arrival or a sick child must
--   always be recordable.
-- * Who collected the learner is recorded (policy: only parents, guardians and people they name in writing).
--   Creche and primary learners always need someone; secondary learners may leave on their own.
-- * One sign-in and one sign-out per learner per day. A guard can undo their own tap within 10 minutes; admins
--   correct any day with a reason. Every step is logged.
--
-- Run AFTER 20261218c_expenses_bank_cash.sql. Safe to run twice. The SQL editor may warn about "destructive
-- operations" because policies and functions are dropped and created again; that is expected.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Settings (one row)

create table if not exists public.learner_gate_settings (
  id boolean primary key default true check (id),
  opens_at time not null default '06:15',
  arrive_by time not null default '07:45',
  gate_closes time not null default '08:00',
  close_creche time not null default '14:00',
  close_primary time not null default '15:00',
  close_secondary time not null default '15:00',
  close_friday time not null default '13:00',
  latest_pickup time not null default '17:00',
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);
insert into public.learner_gate_settings (id) values (true) on conflict (id) do nothing;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. One row per learner per school day

create table if not exists public.learner_gate_log (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  gate_date date not null,
  -- Snapshots, so the record reads the same after a learner changes class or leaves.
  student_name text not null,
  admission_number text,
  class_id uuid references public.classes(id) on delete set null,
  class_name text,
  level text,
  in_at timestamptz,
  in_status text check (in_status is null or in_status in ('on_time', 'late', 'after_gate')),
  in_note text,
  in_by uuid references auth.users(id) on delete set null,
  in_by_name text,
  in_distance_m integer,
  out_at timestamptz,
  out_status text check (out_status is null or out_status in ('normal', 'early', 'late_pickup')),
  out_reason text,
  collected_kind text check (collected_kind is null or collected_kind in ('guardian', 'named', 'alone', 'staff')),
  collected_by text,
  out_by uuid references auth.users(id) on delete set null,
  out_by_name text,
  out_distance_m integer,
  corrected boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (student_id, gate_date),
  constraint learner_gate_log_out_after_in check (out_at is null or in_at is null or out_at >= in_at),
  constraint learner_gate_log_collected check (out_at is null or collected_kind is not null)
);
create index if not exists learner_gate_log_date_idx on public.learner_gate_log (gate_date, class_name);

create table if not exists public.learner_gate_events (
  id uuid primary key default gen_random_uuid(),
  log_id uuid references public.learner_gate_log(id) on delete set null,
  student_id uuid references public.students(id) on delete set null,
  student_name text,
  gate_date date,
  action text not null check (action in ('signed_in', 'signed_out', 'undone_in', 'undone_out', 'corrected', 'settings')),
  detail jsonb not null default '{}'::jsonb,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);
create index if not exists learner_gate_events_created_idx on public.learner_gate_events (created_at desc);
create index if not exists learner_gate_events_student_idx on public.learner_gate_events (student_id, created_at desc);

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Who may do what

-- Runs the gate: admins and Security accounts.
create or replace function public.is_gate_operator()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false) or coalesce((select role::text = 'security' from public.profiles where id = auth.uid()), false);
$$;
revoke all on function public.is_gate_operator() from public, anon;
grant execute on function public.is_gate_operator() to authenticated;

alter table public.learner_gate_settings enable row level security;
alter table public.learner_gate_log enable row level security;
alter table public.learner_gate_events enable row level security;

drop policy if exists learner_gate_settings_read on public.learner_gate_settings;
create policy learner_gate_settings_read on public.learner_gate_settings
  for select to authenticated using (( select public.is_gate_operator() ));

-- The records: admins only (school requirement). Guards see only what the gate functions return.
drop policy if exists learner_gate_log_admin_read on public.learner_gate_log;
create policy learner_gate_log_admin_read on public.learner_gate_log
  for select to authenticated using (( select coalesce(public.is_admin(), false) ));
drop policy if exists learner_gate_events_admin_read on public.learner_gate_events;
create policy learner_gate_events_admin_read on public.learner_gate_events
  for select to authenticated using (( select coalesce(public.is_admin(), false) ));

revoke insert, update, delete, truncate on public.learner_gate_settings from anon, authenticated;
revoke insert, update, delete, truncate on public.learner_gate_log from anon, authenticated;
revoke insert, update, delete, truncate on public.learner_gate_events from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Helpers

create or replace function public.gate_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(full_name), ''), email, 'Staff') from public.profiles where id = auth.uid();
$$;
revoke all on function public.gate_actor_name() from public, anon, authenticated;

-- The closing time that applies to a learner's level on a Lagos date.
create or replace function public.learner_gate_close_time(p_level text, p_date date)
returns time
language sql
stable
security definer
set search_path = public
as $$
  select case
    when extract(isodow from p_date) = 5 then s.close_friday
    when p_level = 'creche' then s.close_creche
    when p_level = 'primary' then s.close_primary
    else s.close_secondary
  end
  from public.learner_gate_settings s where s.id;
$$;
revoke all on function public.learner_gate_close_time(text, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Finding a learner from what the guard typed

create or replace function public.learner_gate_find(p_code text)
returns table (
  student_id uuid, name text, class_name text, level text, admission_number text, photo_url text,
  signed_in_at timestamptz, signed_out_at timestamptz, guardians jsonb
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_digits text := regexp_replace(coalesce(p_code, ''), '\D', '', 'g');
  today date := (now() at time zone 'Africa/Lagos')::date;
begin
  if not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  if v_digits = '' then
    raise exception 'Type the last 3 digits of the admission number.';
  end if;
  return query
    select s.id,
           trim(concat_ws(' ', s.first_name, s.middle_name, s.last_name)),
           c.name,
           coalesce(c.level::text, s.level::text),
           s.admission_number,
           coalesce(s.passport_photo_url, s.profile_photo_url),
           g.in_at,
           g.out_at,
           coalesce((
             select jsonb_agg(jsonb_build_object('name', gu.full_name, 'relationship', sg.relationship)
                              order by sg.is_primary desc, gu.full_name)
               from public.student_guardians sg
               join public.guardians gu on gu.id = sg.guardian_id
              where sg.student_id = s.id
           ), '[]'::jsonb)
      from public.students s
      left join public.classes c on c.id = s.class_id
      left join public.learner_gate_log g on g.student_id = s.id and g.gate_date = today
     where s.status::text in ('enrolled', 'active')
       and s.admission_number is not null
       and (
         case
           when length(v_digits) <= 3 then right(regexp_replace(s.admission_number, '\D', '', 'g'), 3) = lpad(v_digits, 3, '0')
           else regexp_replace(s.admission_number, '\D', '', 'g') = v_digits
                or right(regexp_replace(s.admission_number, '\D', '', 'g'), length(v_digits)) = v_digits
         end
       )
     order by s.last_name, s.first_name
     limit 6;
end;
$$;
revoke all on function public.learner_gate_find(text) from public, anon;
grant execute on function public.learner_gate_find(text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Signing in and out

create or replace function public.learner_gate_sign(
  p_student uuid, p_action text,
  p_lat double precision default null, p_lng double precision default null, p_accuracy double precision default null,
  p_reason text default null, p_collected_kind text default null, p_collected_by text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  now_at timestamptz := now();
  today date := (now() at time zone 'Africa/Lagos')::date;
  now_t time := (now() at time zone 'Africa/Lagos')::time;
  st public.learner_gate_settings;
  s record;
  loc record;
  g public.learner_gate_log;
  v_level text;
  v_status text;
  v_close time;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_by text := nullif(btrim(coalesce(p_collected_by, '')), '');
  v_kind text := nullif(btrim(coalesce(p_collected_kind, '')), '');
begin
  if me is null or not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  if p_action not in ('in', 'out') then
    raise exception 'Choose sign in or sign out.';
  end if;
  if length(coalesce(v_reason, '')) > 300 or length(coalesce(v_by, '')) > 120 then
    raise exception 'The reason or name is too long.';
  end if;
  select * into loc from public.school_place_checked(p_lat, p_lng, p_accuracy);
  select * into st from public.learner_gate_settings where id;

  select s0.id, trim(concat_ws(' ', s0.first_name, s0.last_name)) as name, s0.admission_number, s0.status::text as status,
         s0.class_id, c.name as class_name, coalesce(c.level::text, s0.level::text) as level
    into s
    from public.students s0 left join public.classes c on c.id = s0.class_id
   where s0.id = p_student;
  if not found or s.status not in ('enrolled', 'active') then
    raise exception 'This learner isn''t on the school roll. Check the number, or ask an admin.';
  end if;
  v_level := s.level;

  select * into g from public.learner_gate_log where student_id = p_student and gate_date = today for update;

  if p_action = 'in' then
    if g.in_at is not null then
      raise exception '% already signed in today at %.', s.name, to_char(g.in_at at time zone 'Africa/Lagos', 'FMHH12:MI am');
    end if;
    if now_t < st.opens_at then
      raise exception 'The gate register opens at %.', to_char(st.opens_at, 'FMHH12:MI am');
    end if;
    v_status := case when now_t <= st.arrive_by + interval '59 seconds' then 'on_time'
                     when now_t < st.gate_closes then 'late'
                     else 'after_gate' end;
    if v_status = 'after_gate' and v_reason is null then
      raise exception 'The gate closed at %. Write why % is late (for example: hospital appointment).', to_char(st.gate_closes, 'FMHH12:MI am'), s.name;
    end if;
    if g.id is null then
      insert into public.learner_gate_log (student_id, gate_date, student_name, admission_number, class_id, class_name, level,
                                           in_at, in_status, in_note, in_by, in_by_name, in_distance_m)
      values (p_student, today, s.name, s.admission_number, s.class_id, s.class_name, v_level,
              now_at, v_status, v_reason, me, public.gate_actor_name(), loc.distance_m)
      returning * into g;
    else
      update public.learner_gate_log
         set in_at = now_at, in_status = v_status, in_note = v_reason, in_by = me, in_by_name = public.gate_actor_name(),
             in_distance_m = loc.distance_m, updated_at = now()
       where id = g.id
      returning * into g;
    end if;
    insert into public.learner_gate_events (log_id, student_id, student_name, gate_date, action, detail, done_by, done_by_name)
    values (g.id, p_student, s.name, today, 'signed_in', jsonb_build_object('status', v_status, 'note', v_reason), me, public.gate_actor_name());
    return jsonb_build_object('action', 'in', 'name', s.name, 'status', v_status, 'at', now_at, 'log_id', g.id);
  end if;

  -- Signing out
  if g.out_at is not null then
    raise exception '% already signed out today at %.', s.name, to_char(g.out_at at time zone 'Africa/Lagos', 'FMHH12:MI am');
  end if;
  if v_kind is null or v_kind not in ('guardian', 'named', 'alone', 'staff') then
    raise exception 'Choose who is collecting %.', s.name;
  end if;
  if v_kind = 'alone' and v_level in ('creche', 'primary') then
    raise exception 'Creche and primary learners must be collected by a parent, guardian or someone the parent named.';
  end if;
  if v_kind in ('guardian', 'named', 'staff') and v_by is null then
    raise exception 'Write the name of the person collecting %.', s.name;
  end if;
  if v_kind = 'alone' then
    v_by := null;
  end if;
  if g.in_at is null and v_reason is null then
    raise exception '% wasn''t signed in this morning. Write why (for example: came in by car before the register opened).', s.name;
  end if;
  v_close := public.learner_gate_close_time(v_level, today);
  v_status := case when extract(isodow from today) in (6, 7) then 'normal'
                   when now_t < v_close then 'early'
                   when now_t > st.latest_pickup then 'late_pickup'
                   else 'normal' end;
  if v_status = 'early' and v_reason is null then
    raise exception '% is leaving before closing time (%). Write why (for example: sick, collected by mother).', s.name, to_char(v_close, 'FMHH12:MI am');
  end if;
  if g.id is null then
    insert into public.learner_gate_log (student_id, gate_date, student_name, admission_number, class_id, class_name, level,
                                         out_at, out_status, out_reason, collected_kind, collected_by, out_by, out_by_name, out_distance_m)
    values (p_student, today, s.name, s.admission_number, s.class_id, s.class_name, v_level,
            now_at, v_status, v_reason, v_kind, v_by, me, public.gate_actor_name(), loc.distance_m)
    returning * into g;
  else
    update public.learner_gate_log
       set out_at = now_at, out_status = v_status, out_reason = v_reason, collected_kind = v_kind, collected_by = v_by,
           out_by = me, out_by_name = public.gate_actor_name(), out_distance_m = loc.distance_m, updated_at = now()
     where id = g.id
    returning * into g;
  end if;
  insert into public.learner_gate_events (log_id, student_id, student_name, gate_date, action, detail, done_by, done_by_name)
  values (g.id, p_student, s.name, today, 'signed_out',
          jsonb_build_object('status', v_status, 'reason', v_reason, 'collected_kind', v_kind, 'collected_by', v_by), me, public.gate_actor_name());
  return jsonb_build_object('action', 'out', 'name', s.name, 'status', v_status, 'at', now_at, 'log_id', g.id);
end;
$$;
revoke all on function public.learner_gate_sign(uuid, text, double precision, double precision, double precision, text, text, text) from public, anon;
grant execute on function public.learner_gate_sign(uuid, text, double precision, double precision, double precision, text, text, text) to authenticated;

-- A guard's own taps today (to check, and to undo a mistake within 10 minutes).
create or replace function public.learner_gate_my_recent()
returns table (log_id uuid, name text, class_name text, action text, at timestamptz, status text, can_undo boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  today date := (now() at time zone 'Africa/Lagos')::date;
begin
  if not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  return query
    select * from (
      select g.id, g.student_name, g.class_name, 'in'::text, g.in_at, g.in_status, (g.in_at > now() - interval '10 minutes' and g.out_at is null)
        from public.learner_gate_log g where g.gate_date = today and g.in_by = auth.uid() and g.in_at is not null
      union all
      select g.id, g.student_name, g.class_name, 'out'::text, g.out_at, g.out_status, (g.out_at > now() - interval '10 minutes')
        from public.learner_gate_log g where g.gate_date = today and g.out_by = auth.uid() and g.out_at is not null
    ) x
    order by 5 desc
    limit 8;
end;
$$;
revoke all on function public.learner_gate_my_recent() from public, anon;
grant execute on function public.learner_gate_my_recent() to authenticated;

create or replace function public.learner_gate_undo(p_log uuid, p_action text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  g public.learner_gate_log;
begin
  if not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  select * into g from public.learner_gate_log where id = p_log for update;
  if not found then
    raise exception 'That entry no longer exists.';
  end if;
  if p_action = 'out' then
    if g.out_at is null or g.out_by is distinct from auth.uid() or g.out_at < now() - interval '10 minutes' then
      raise exception 'Only your own sign-out from the last 10 minutes can be undone. Ask an admin to correct it.';
    end if;
    update public.learner_gate_log
       set out_at = null, out_status = null, out_reason = null, collected_kind = null, collected_by = null,
           out_by = null, out_by_name = null, out_distance_m = null, updated_at = now()
     where id = g.id;
  elsif p_action = 'in' then
    if g.in_at is null or g.in_by is distinct from auth.uid() or g.in_at < now() - interval '10 minutes' or g.out_at is not null then
      raise exception 'Only your own sign-in from the last 10 minutes can be undone. Ask an admin to correct it.';
    end if;
    update public.learner_gate_log
       set in_at = null, in_status = null, in_note = null, in_by = null, in_by_name = null, in_distance_m = null, updated_at = now()
     where id = g.id;
  else
    raise exception 'Choose the sign-in or the sign-out.';
  end if;
  insert into public.learner_gate_events (log_id, student_id, student_name, gate_date, action, detail, done_by, done_by_name)
  values (g.id, g.student_id, g.student_name, g.gate_date, case when p_action = 'in' then 'undone_in' else 'undone_out' end,
          jsonb_build_object('was', case when p_action = 'in' then g.in_at else g.out_at end), auth.uid(), public.gate_actor_name());
  -- An empty day is removed so the learner simply shows as "not signed in".
  delete from public.learner_gate_log where id = g.id and in_at is null and out_at is null;
end;
$$;
revoke all on function public.learner_gate_undo(uuid, text) from public, anon;
grant execute on function public.learner_gate_undo(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Admin corrections and settings

create or replace function public.learner_gate_correct(
  p_student uuid, p_date date, p_in time, p_out time, p_reason text,
  p_collected_kind text default null, p_collected_by text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  g public.learner_gate_log;
  st public.learner_gate_settings;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_in timestamptz := case when p_in is null then null else (p_date + p_in) at time zone 'Africa/Lagos' end;
  v_out timestamptz := case when p_out is null then null else (p_date + p_out) at time zone 'Africa/Lagos' end;
  v_level text;
  v_close time;
  v_kind text := nullif(btrim(coalesce(p_collected_kind, '')), '');
  v_by text := nullif(btrim(coalesce(p_collected_by, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can correct the gate register.';
  end if;
  if v_reason is null then
    raise exception 'Say why you are correcting this day.';
  end if;
  if p_date is null or p_date > (now() at time zone 'Africa/Lagos')::date then
    raise exception 'Choose a date that isn''t in the future.';
  end if;
  if v_in is not null and v_out is not null and v_out < v_in then
    raise exception 'The sign-out time is before the sign-in time.';
  end if;
  if v_out is not null and (v_kind is null or v_kind not in ('guardian', 'named', 'alone', 'staff')) then
    raise exception 'Choose who collected the learner.';
  end if;
  select * into st from public.learner_gate_settings where id;
  select s0.id, trim(concat_ws(' ', s0.first_name, s0.last_name)) as name, s0.admission_number, s0.class_id, c.name as class_name,
         coalesce(c.level::text, s0.level::text) as level
    into s
    from public.students s0 left join public.classes c on c.id = s0.class_id where s0.id = p_student;
  if not found then
    raise exception 'This learner record no longer exists.';
  end if;
  v_level := s.level;
  v_close := public.learner_gate_close_time(v_level, p_date);

  select * into g from public.learner_gate_log where student_id = p_student and gate_date = p_date for update;
  if g.id is null then
    if v_in is null and v_out is null then
      raise exception 'Enter a sign-in or sign-out time.';
    end if;
    insert into public.learner_gate_log (student_id, gate_date, student_name, admission_number, class_id, class_name, level)
    values (p_student, p_date, s.name, s.admission_number, s.class_id, s.class_name, v_level)
    returning * into g;
  end if;

  update public.learner_gate_log
     set in_at = v_in,
         in_status = case when v_in is null then null
                          when p_in <= st.arrive_by + interval '59 seconds' then 'on_time'
                          when p_in < st.gate_closes then 'late' else 'after_gate' end,
         in_note = case when v_in is null then null else coalesce(in_note, v_reason) end,
         in_by = case when v_in is null then null else coalesce(in_by, auth.uid()) end,
         in_by_name = case when v_in is null then null else coalesce(in_by_name, public.gate_actor_name()) end,
         out_at = v_out,
         out_status = case when v_out is null then null
                           when extract(isodow from p_date) in (6, 7) then 'normal'
                           when p_out < v_close then 'early'
                           when p_out > st.latest_pickup then 'late_pickup' else 'normal' end,
         out_reason = case when v_out is null then null else coalesce(out_reason, v_reason) end,
         collected_kind = case when v_out is null then null else v_kind end,
         collected_by = case when v_out is null or v_kind = 'alone' then null else v_by end,
         out_by = case when v_out is null then null else coalesce(out_by, auth.uid()) end,
         out_by_name = case when v_out is null then null else coalesce(out_by_name, public.gate_actor_name()) end,
         corrected = true,
         updated_at = now()
   where id = g.id;

  insert into public.learner_gate_events (log_id, student_id, student_name, gate_date, action, detail, done_by, done_by_name)
  values (g.id, p_student, s.name, p_date, 'corrected',
          jsonb_build_object('reason', v_reason, 'in_was', g.in_at, 'out_was', g.out_at, 'in', v_in, 'out', v_out,
                             'collected_kind', v_kind, 'collected_by', v_by),
          auth.uid(), public.gate_actor_name());

  delete from public.learner_gate_log where id = g.id and in_at is null and out_at is null;
end;
$$;
revoke all on function public.learner_gate_correct(uuid, date, time, time, text, text, text) from public, anon;
grant execute on function public.learner_gate_correct(uuid, date, time, time, text, text, text) to authenticated;

create or replace function public.learner_gate_save_settings(
  p_opens_at time, p_arrive_by time, p_gate_closes time, p_close_creche time, p_close_primary time,
  p_close_secondary time, p_close_friday time, p_latest_pickup time
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change the gate times.';
  end if;
  if p_opens_at is null or p_arrive_by is null or p_gate_closes is null or p_close_creche is null or p_close_primary is null
     or p_close_secondary is null or p_close_friday is null or p_latest_pickup is null then
    raise exception 'Fill in every time.';
  end if;
  if not (p_opens_at < p_arrive_by and p_arrive_by <= p_gate_closes) then
    raise exception 'The times must run in order: register opens, then late from, then gate closes.';
  end if;
  if greatest(p_close_creche, p_close_primary, p_close_secondary, p_close_friday) > p_latest_pickup then
    raise exception 'The latest pick-up time must be after every closing time.';
  end if;
  update public.learner_gate_settings
     set opens_at = p_opens_at, arrive_by = p_arrive_by, gate_closes = p_gate_closes, close_creche = p_close_creche,
         close_primary = p_close_primary, close_secondary = p_close_secondary, close_friday = p_close_friday,
         latest_pickup = p_latest_pickup, updated_at = now(), updated_by = auth.uid()
   where id;
  insert into public.learner_gate_events (action, detail, done_by, done_by_name)
  values ('settings', jsonb_build_object('opens_at', p_opens_at, 'arrive_by', p_arrive_by, 'gate_closes', p_gate_closes,
          'close_creche', p_close_creche, 'close_primary', p_close_primary, 'close_secondary', p_close_secondary,
          'close_friday', p_close_friday, 'latest_pickup', p_latest_pickup), auth.uid(), public.gate_actor_name());
end;
$$;
revoke all on function public.learner_gate_save_settings(time, time, time, time, time, time, time, time) from public, anon;
grant execute on function public.learner_gate_save_settings(time, time, time, time, time, time, time, time) to authenticated;
