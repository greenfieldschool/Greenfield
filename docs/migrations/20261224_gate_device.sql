-- One approved gate device (school request, 24 Dec 2026).
--
-- The security post uses an old iPad with no GPS: it finds its place from Wi-Fi, which can be less exact than the
-- 50 m the school asks for. An admin can now approve ONE device as the gate device. That device may sign learners in
-- and out with a less exact reading, up to a limit the admin sets (100 m to start, 200 m at most).
--
-- What does not change:
-- * Every other device, and staff signing in and out on any device (the gate device too), keeps the 50 m rule.
-- * The gate device must still be inside the school compound, and still needs a Security or admin account.
--
-- How a device is approved: an admin makes a one-time code (Learner gate register > Times & log), and Security types
-- it on the iPad within 15 minutes. No admin account goes on the iPad. The iPad then keeps a long secret that only
-- the website's server can read; the database keeps a scrambled copy (hash), never the secret or the code. Five
-- wrong codes cancel it. Approving another device switches the first one off. Switching off works on the next entry,
-- because every entry checks. Everything is in the gate log.
--
-- Run AFTER 20261218d_learner_gate_register.sql. Safe to run twice. The SQL editor may warn about "destructive
-- operations" because a policy and a rule are dropped and created again; that is expected.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. The approved device (and earlier ones, for the record)

create table if not exists public.learner_gate_devices (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 60),
  max_accuracy_m integer not null default 100 check (max_accuracy_m between 50 and 200),
  -- Waiting for its code: code_hash is set. Approved: token_hash is set. Switched off: off_at is set.
  code_hash text,
  code_expires_at timestamptz,
  code_wrong_tries integer not null default 0,
  token_hash text unique,
  approved_by uuid references auth.users(id) on delete set null,
  approved_by_name text,
  created_at timestamptz not null default now(),
  paired_at timestamptz,
  paired_by_name text,
  last_used_at timestamptz,
  last_accuracy_m integer,
  off_at timestamptz,
  off_by_name text
);
-- At most one approved device, and at most one waiting for its code.
create unique index if not exists learner_gate_devices_one_approved on public.learner_gate_devices ((true))
  where token_hash is not null and off_at is null;
create unique index if not exists learner_gate_devices_one_waiting on public.learner_gate_devices ((true))
  where token_hash is null and off_at is null;

alter table public.learner_gate_devices enable row level security;
drop policy if exists learner_gate_devices_admin_read on public.learner_gate_devices;
create policy learner_gate_devices_admin_read on public.learner_gate_devices
  for select to authenticated using (( select coalesce(public.is_admin(), false) ));

-- Admins read everything except the scrambled code and secret, which nobody needs to see.
revoke all on public.learner_gate_devices from anon, authenticated;
grant select (id, name, max_accuracy_m, code_expires_at, approved_by_name, created_at, paired_at, paired_by_name,
              last_used_at, last_accuracy_m, off_at, off_by_name)
  on public.learner_gate_devices to authenticated;

alter table public.learner_gate_events drop constraint if exists learner_gate_events_action_check;
alter table public.learner_gate_events add constraint learner_gate_events_action_check
  check (action in ('signed_in', 'signed_out', 'undone_in', 'undone_out', 'corrected', 'settings',
                    'device_code', 'device_approved', 'device_limit', 'device_off'));

create or replace function public.learner_gate_hash(p_text text)
returns text
language sql
immutable
set search_path = public
as $$
  select encode(sha256(convert_to(coalesce(p_text, ''), 'UTF8')), 'hex');
$$;
revoke all on function public.learner_gate_hash(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Admins: make a code, change the limit, switch the device off

create or replace function public.learner_gate_device_code(p_name text, p_limit integer default 100)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := nullif(btrim(coalesce(p_name, '')), '');
  v_code text;
  v_until timestamptz := now() + interval '15 minutes';
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can approve the gate device.';
  end if;
  if v_name is null or length(v_name) > 60 then
    raise exception 'Give the device a short name, for example: Security post iPad.';
  end if;
  if p_limit is null or p_limit not between 50 and 200 then
    raise exception 'Choose a limit from 50 m to 200 m.';
  end if;
  -- A code that was never used is replaced by the new one.
  delete from public.learner_gate_devices where token_hash is null and off_at is null;
  v_code := lpad(((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))::bit(32)::bigint) % 100000000)::text, 8, '0');
  insert into public.learner_gate_devices (name, max_accuracy_m, code_hash, code_expires_at, approved_by, approved_by_name)
  values (v_name, p_limit, public.learner_gate_hash(v_code), v_until, auth.uid(), public.gate_actor_name());
  insert into public.learner_gate_events (action, detail, done_by, done_by_name)
  values ('device_code', jsonb_build_object('device', v_name, 'limit_m', p_limit), auth.uid(), public.gate_actor_name());
  return jsonb_build_object('code', v_code, 'expires_at', v_until);
end;
$$;
revoke all on function public.learner_gate_device_code(text, integer) from public, anon;
grant execute on function public.learner_gate_device_code(text, integer) to authenticated;

create or replace function public.learner_gate_device_limit(p_id uuid, p_limit integer)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.learner_gate_devices;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change the gate device.';
  end if;
  if p_limit is null or p_limit not between 50 and 200 then
    raise exception 'Choose a limit from 50 m to 200 m.';
  end if;
  select * into d from public.learner_gate_devices where id = p_id and off_at is null for update;
  if not found then
    raise exception 'That device is no longer approved.';
  end if;
  if d.max_accuracy_m = p_limit then
    return;
  end if;
  update public.learner_gate_devices set max_accuracy_m = p_limit where id = d.id;
  insert into public.learner_gate_events (action, detail, done_by, done_by_name)
  values ('device_limit', jsonb_build_object('device', d.name, 'limit_m', p_limit, 'was_m', d.max_accuracy_m), auth.uid(), public.gate_actor_name());
end;
$$;
revoke all on function public.learner_gate_device_limit(uuid, integer) from public, anon;
grant execute on function public.learner_gate_device_limit(uuid, integer) to authenticated;

create or replace function public.learner_gate_device_off(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.learner_gate_devices;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can switch off the gate device.';
  end if;
  update public.learner_gate_devices
     set off_at = now(), off_by_name = public.gate_actor_name(), code_hash = null
   where id = p_id and off_at is null
  returning * into d;
  if not found then
    return;  -- already off: pressing twice does no harm
  end if;
  insert into public.learner_gate_events (action, detail, done_by, done_by_name)
  values ('device_off', jsonb_build_object('device', d.name), auth.uid(), public.gate_actor_name());
end;
$$;
revoke all on function public.learner_gate_device_off(uuid) from public, anon;
grant execute on function public.learner_gate_device_off(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. On the device: type the code, and ask whether this device is approved

-- A wrong code is returned as a message, not raised: raising would undo the count of wrong tries.
create or replace function public.learner_gate_device_pair(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_code text := regexp_replace(coalesce(p_code, ''), '\D', '', 'g');
  d public.learner_gate_devices;
  v_old text;
  v_token text;
begin
  if not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  select * into d from public.learner_gate_devices where token_hash is null and off_at is null for update;
  if not found or d.code_expires_at < now() or d.code_wrong_tries >= 5 then
    return jsonb_build_object('ok', false, 'error', 'There is no code waiting, or it has run out. Ask an admin for a new one.');
  end if;
  if length(v_code) <> 8 or public.learner_gate_hash(v_code) is distinct from d.code_hash then
    update public.learner_gate_devices set code_wrong_tries = code_wrong_tries + 1 where id = d.id;
    return jsonb_build_object('ok', false, 'error',
      case when d.code_wrong_tries >= 4 then 'Too many wrong codes. Ask an admin for a new one.'
           else 'That code isn''t right. Check the 8 digits and try again.' end);
  end if;

  -- One gate device: the one before it stops here.
  update public.learner_gate_devices
     set off_at = now(), off_by_name = 'Replaced by ' || d.name
   where token_hash is not null and off_at is null
  returning name into v_old;
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  update public.learner_gate_devices
     set token_hash = public.learner_gate_hash(v_token), code_hash = null, code_expires_at = null,
         paired_at = now(), paired_by_name = public.gate_actor_name()
   where id = d.id;
  insert into public.learner_gate_events (action, detail, done_by, done_by_name)
  values ('device_approved', jsonb_build_object('device', d.name, 'limit_m', d.max_accuracy_m, 'approved_by', d.approved_by_name, 'replaced', v_old),
          auth.uid(), public.gate_actor_name());
  return jsonb_build_object('ok', true, 'token', v_token, 'name', d.name, 'max_accuracy_m', d.max_accuracy_m);
end;
$$;
revoke all on function public.learner_gate_device_pair(text) from public, anon;
grant execute on function public.learner_gate_device_pair(text) to authenticated;

create or replace function public.learner_gate_device_status(p_device text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  d public.learner_gate_devices;
begin
  if not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  select * into d from public.learner_gate_devices where token_hash = public.learner_gate_hash(p_device) and off_at is null;
  if not found then
    return jsonb_build_object('approved', false);
  end if;
  return jsonb_build_object('approved', true, 'name', d.name, 'max_accuracy_m', d.max_accuracy_m);
end;
$$;
revoke all on function public.learner_gate_device_status(text) from public, anon;
grant execute on function public.learner_gate_device_status(text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Signing learners: the same rules, with the location checked first by one of two doors

-- The gate register's rules (times, reasons, collection, once a day) from 20261218d, unchanged. The location has
-- already been checked by the function that calls this; nobody can call it directly.
create or replace function public.learner_gate_record(
  p_student uuid, p_action text, p_distance integer, p_where jsonb,
  p_reason text, p_collected_kind text, p_collected_by text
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
              now_at, v_status, v_reason, me, public.gate_actor_name(), p_distance)
      returning * into g;
    else
      update public.learner_gate_log
         set in_at = now_at, in_status = v_status, in_note = v_reason, in_by = me, in_by_name = public.gate_actor_name(),
             in_distance_m = p_distance, updated_at = now()
       where id = g.id
      returning * into g;
    end if;
    insert into public.learner_gate_events (log_id, student_id, student_name, gate_date, action, detail, done_by, done_by_name)
    values (g.id, p_student, s.name, today, 'signed_in', jsonb_build_object('status', v_status, 'note', v_reason) || coalesce(p_where, '{}'::jsonb), me, public.gate_actor_name());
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
            now_at, v_status, v_reason, v_kind, v_by, me, public.gate_actor_name(), p_distance)
    returning * into g;
  else
    update public.learner_gate_log
       set out_at = now_at, out_status = v_status, out_reason = v_reason, collected_kind = v_kind, collected_by = v_by,
           out_by = me, out_by_name = public.gate_actor_name(), out_distance_m = p_distance, updated_at = now()
     where id = g.id
    returning * into g;
  end if;
  insert into public.learner_gate_events (log_id, student_id, student_name, gate_date, action, detail, done_by, done_by_name)
  values (g.id, p_student, s.name, today, 'signed_out',
          jsonb_build_object('status', v_status, 'reason', v_reason, 'collected_kind', v_kind, 'collected_by', v_by)
            || coalesce(p_where, '{}'::jsonb), me, public.gate_actor_name());
  return jsonb_build_object('action', 'out', 'name', s.name, 'status', v_status, 'at', now_at, 'log_id', g.id);
end;
$$;
revoke all on function public.learner_gate_record(uuid, text, integer, jsonb, text, text, text) from public, anon, authenticated;

-- Any device: 50 m or better (school_place_checked), as before.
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
  loc record;
begin
  if auth.uid() is null or not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  select * into loc from public.school_place_checked(p_lat, p_lng, p_accuracy);
  return public.learner_gate_record(p_student, p_action, loc.distance_m, jsonb_build_object('accuracy_m', loc.accuracy_m),
                                    p_reason, p_collected_kind, p_collected_by);
end;
$$;
revoke all on function public.learner_gate_sign(uuid, text, double precision, double precision, double precision, text, text, text) from public, anon;
grant execute on function public.learner_gate_sign(uuid, text, double precision, double precision, double precision, text, text, text) to authenticated;

-- The approved gate device: its own limit instead of 50 m. A device that isn't approved (or no longer is) gets
-- exactly the ordinary rule.
create or replace function public.learner_gate_sign_device(
  p_device text, p_student uuid, p_action text,
  p_lat double precision default null, p_lng double precision default null, p_accuracy double precision default null,
  p_reason text default null, p_collected_kind text default null, p_collected_by text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  d public.learner_gate_devices;
  loc record;
  v_result jsonb;
begin
  if auth.uid() is null or not coalesce(public.is_gate_operator(), false) then
    raise exception 'Only security staff and admins can use the gate register.';
  end if;
  select * into d from public.learner_gate_devices where token_hash = public.learner_gate_hash(p_device) and off_at is null;
  if not found then
    return public.learner_gate_sign(p_student, p_action, p_lat, p_lng, p_accuracy, p_reason, p_collected_kind, p_collected_by);
  end if;

  select * into loc from public.staff_place_of(p_lat, p_lng, p_accuracy);
  if loc.place = 'no_location' then
    raise exception 'The location is needed to sign learners in or out. Allow location for this site on the gate device and try again.';
  end if;
  if loc.place in ('on_site', 'away') and (loc.accuracy_m is null or loc.accuracy_m > d.max_accuracy_m) then
    raise exception 'The gate device can only tell where it is to within % m; its limit is % m. Check Wi-Fi is on, move it near a window and try again.',
      coalesce(loc.accuracy_m::text, 'an unknown number of'), d.max_accuracy_m;
  end if;
  if loc.place = 'away' then
    raise exception 'The gate device reads as % m from %. Signing in and out only works inside the school compound.', loc.distance_m, loc.site_name;
  end if;

  v_result := public.learner_gate_record(p_student, p_action, loc.distance_m,
    jsonb_build_object('accuracy_m', loc.accuracy_m, 'gate_device', d.name), p_reason, p_collected_kind, p_collected_by);
  update public.learner_gate_devices set last_used_at = now(), last_accuracy_m = loc.accuracy_m where id = d.id;
  return v_result;
end;
$$;
revoke all on function public.learner_gate_sign_device(text, uuid, text, double precision, double precision, double precision, text, text, text) from public, anon;
grant execute on function public.learner_gate_sign_device(text, uuid, text, double precision, double precision, double precision, text, text, text) to authenticated;
