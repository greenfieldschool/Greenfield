-- Staff attendance: signing in and out with location (27 Nov 2026). Run AFTER 20261127c_exam_session_code_required.sql.
-- Safe to run twice. The SQL editor may warn about "destructive operations": that is only the
-- "drop policy / drop trigger if exists" lines that replace older versions of the same rules. No data is removed.
--
-- What it does
-- 1. Every member of staff (admin, teacher, front desk, nurse; super admins only if switched on) signs in when they
--    arrive and out when they leave, on the dashboard. Their phone or computer shares its location for that moment;
--    the database works out how far they are from the school building and keeps ONLY that distance (and how
--    accurate the reading was), never where they were (Nigeria Data Protection Act 2023: the minimum for the job).
-- 2. Sign-in places (staff_attendance_sites): the school building's location and how far from the building still
--    counts as "at school" (the radius, default 150 m, so the gate, car park and grounds count). Set by an admin.
-- 3. Times come from the staff policy ("Starting and closing times"): everyone by 7:15 am; teaching staff close
--    3:30 pm (Friday 1:30), staff on duty 4:00 pm (Friday 2:00), admin staff 5:00 pm (Friday 3:00). Stored as
--    settings so the school can change them with the policy. Each sign-in keeps the times that applied that day,
--    so changing a setting later never changes an old day's "late".
-- 4. Away from school or no location: recorded and flagged for admins (default), or refused when an admin switches
--    on "Only accept sign-ins at school".
-- 5. Admins correct a day (forgotten sign-out, signed in on a colleague's phone …) with a reason, record absences
--    (sick, permission, official duty, leave, training) and days the school is closed. Every correction is logged
--    with who did it.
-- No pay is deducted by the system: penalties stay a decision for management (staff policy, corrective measures).
--
-- Who can see what
-- - Each member of staff sees their own days and absences. Admins see everyone's, and the log.
-- - Parents, learners and signed-out visitors see nothing.
-- - All writes go through the functions below; nobody can insert, change or delete rows directly.

-- --------------------------------------------------------------------------------------------------------------

-- Settings: one row.
create table if not exists public.staff_attendance_settings (
  id boolean primary key default true check (id),
  arrive_by time not null default '07:15',
  teaching_close time not null default '15:30',
  teaching_close_friday time not null default '13:30',
  duty_close time not null default '16:00',
  duty_close_friday time not null default '14:00',
  admin_close time not null default '17:00',
  admin_close_friday time not null default '15:00',
  -- false: sign-ins away from school or without a location are kept and flagged; true: they are refused.
  require_on_site boolean not null default false,
  -- The first day sign-ins were recorded: absences are only counted from this day (set by the first sign-in).
  counting_from date,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.staff_attendance_settings (id) values (true) on conflict (id) do nothing;

-- Sign-in places: the school building (and any other campus building).
create table if not exists public.staff_attendance_sites (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 80),
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  -- How far from the building still counts as "at school", in metres.
  radius_m integer not null default 150 check (radius_m between 30 and 2000),
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Who is expected to sign in, and which closing time applies to them. No row = the default for their role.
create table if not exists public.staff_attendance_people (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  hours_group text not null check (hours_group in ('teaching', 'duty', 'admin')),
  expected boolean not null default true,
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

-- One row per member of staff per day.
create table if not exists public.staff_attendance (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  staff_name text not null,
  work_date date not null,
  signed_in_at timestamptz not null,
  -- on_site | away | no_location (location not shared or not available) | not_checked (no school building set yet)
  -- | by_admin (entered or corrected by an admin)
  in_place text not null check (in_place in ('on_site', 'away', 'no_location', 'not_checked', 'by_admin')),
  in_distance_m integer check (in_distance_m >= 0),
  in_accuracy_m integer check (in_accuracy_m >= 0),
  in_site_id uuid references public.staff_attendance_sites(id) on delete set null,
  signed_out_at timestamptz,
  out_place text check (out_place in ('on_site', 'away', 'no_location', 'not_checked', 'by_admin')),
  out_distance_m integer check (out_distance_m >= 0),
  out_accuracy_m integer check (out_accuracy_m >= 0),
  out_site_id uuid references public.staff_attendance_sites(id) on delete set null,
  -- The rule that applied that day (snapshot): null on weekends, when nobody is judged late or early.
  hours_group text check (hours_group in ('teaching', 'duty', 'admin')),
  due_in time,
  due_out time,
  corrected boolean not null default false,
  created_at timestamptz not null default now(),
  constraint staff_attendance_out_after_in check (signed_out_at is null or signed_out_at >= signed_in_at),
  constraint staff_attendance_out_place check ((signed_out_at is null) = (out_place is null))
);
create unique index if not exists staff_attendance_user_day on public.staff_attendance (user_id, work_date);
create index if not exists staff_attendance_day on public.staff_attendance (work_date);

-- Absences recorded by an admin (a day or a run of days). Withdrawn, never deleted.
create table if not exists public.staff_absences (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete set null,
  staff_name text not null,
  starts_on date not null,
  ends_on date not null,
  reason text not null check (reason in ('sick', 'permission', 'official_duty', 'leave', 'training', 'other')),
  has_document boolean not null default false,
  note text check (note is null or length(note) <= 500),
  recorded_by uuid references public.profiles(id) on delete set null,
  recorded_by_name text,
  recorded_at timestamptz not null default now(),
  withdrawn_at timestamptz,
  withdrawn_by_name text,
  withdrawn_reason text,
  constraint staff_absences_dates check (ends_on >= starts_on and ends_on - starts_on <= 366),
  constraint staff_absences_other_note check (reason <> 'other' or length(btrim(coalesce(note, ''))) >= 3)
);
create index if not exists staff_absences_user on public.staff_absences (user_id, starts_on);
create index if not exists staff_absences_dates on public.staff_absences (starts_on, ends_on);

-- Days the school is closed (public holidays, mid-term break): nobody is expected to sign in.
create table if not exists public.staff_attendance_closed_days (
  day date primary key,
  reason text not null check (length(btrim(reason)) between 2 and 120),
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);

-- The log: corrections, absences, settings and places, with who did it.
create table if not exists public.staff_attendance_events (
  id uuid primary key default gen_random_uuid(),
  action text not null,
  user_id uuid references public.profiles(id) on delete set null,
  staff_name text,
  work_date date,
  details jsonb not null default '{}'::jsonb,
  reason text,
  done_by uuid references public.profiles(id) on delete set null,
  done_by_name text,
  done_at timestamptz not null default now()
);
create index if not exists staff_attendance_events_done_at on public.staff_attendance_events (done_at desc);

-- --------------------------------------------------------------------------------------------------------------
-- Helpers

-- Metres between two points on the earth (haversine).
create or replace function public.staff_distance_m(lat1 double precision, lng1 double precision, lat2 double precision, lng2 double precision)
returns double precision
language sql
immutable
as $$
  select 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2)
    + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)
  ));
$$;

-- The closing-time group for a member of staff: their own setting, or teaching for teachers and admin for the rest.
create or replace function public.staff_hours_group(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select hours_group from public.staff_attendance_people where user_id = p_user),
    case when (select role::text from public.profiles where id = p_user) = 'teacher' then 'teaching' else 'admin' end
  );
$$;

create or replace function public.staff_name_of(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(full_name), ''), email, 'Staff member') from public.profiles where id = p_user;
$$;

-- The times that apply to a person on a day: null on Saturday and Sunday.
create or replace function public.staff_due_times(p_user uuid, p_day date, out hours_group text, out due_in time, out due_out time)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.staff_attendance_settings;
  dow int := extract(isodow from p_day);
begin
  hours_group := public.staff_hours_group(p_user);
  if dow > 5 then
    return;
  end if;
  select * into s from public.staff_attendance_settings where id;
  if s is null then
    return;
  end if;
  due_in := s.arrive_by;
  due_out := case hours_group
    when 'teaching' then case when dow = 5 then s.teaching_close_friday else s.teaching_close end
    when 'duty' then case when dow = 5 then s.duty_close_friday else s.duty_close end
    else case when dow = 5 then s.admin_close_friday else s.admin_close end
  end;
end;
$$;

-- Where a reading is: the nearest active sign-in place, the distance from that building, and whether it counts.
create or replace function public.staff_place_of(
  p_lat double precision, p_lng double precision, p_accuracy double precision,
  out place text, out distance_m integer, out accuracy_m integer, out site_id uuid, out site_name text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  best record;
begin
  accuracy_m := case when p_accuracy is null or p_accuracy < 0 then null else least(round(p_accuracy), 100000)::int end;
  if p_lat is null or p_lng is null then
    place := case when exists (select 1 from public.staff_attendance_sites where active) then 'no_location' else 'not_checked' end;
    accuracy_m := null;
    return;
  end if;
  if p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'The location from this device could not be read. Try again.';
  end if;
  select s.id, s.name, s.radius_m, public.staff_distance_m(s.latitude, s.longitude, p_lat, p_lng) as d
    into best
  from public.staff_attendance_sites s
  where s.active
  order by 4
  limit 1;
  if best is null then
    place := 'not_checked';
    return;
  end if;
  distance_m := round(best.d)::int;
  site_id := best.id;
  site_name := best.name;
  -- A phone's reading wobbles: allow up to 50 m of its stated accuracy on top of the radius, never more.
  place := case when best.d <= best.radius_m + least(coalesce(p_accuracy, 0), 50) then 'on_site' else 'away' end;
end;
$$;

create or replace function public.staff_attendance_log(
  p_action text, p_user uuid, p_day date, p_details jsonb, p_reason text
)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.staff_attendance_events (action, user_id, staff_name, work_date, details, reason, done_by, done_by_name)
  values (p_action, p_user, case when p_user is null then null else public.staff_name_of(p_user) end, p_day,
          coalesce(p_details, '{}'::jsonb), p_reason, auth.uid(), public.staff_name_of(auth.uid()));
$$;

-- --------------------------------------------------------------------------------------------------------------
-- Signing in and out (every member of staff, for themselves)

create or replace function public.staff_sign(
  p_action text,
  p_lat double precision default null,
  p_lng double precision default null,
  p_accuracy double precision default null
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
  s public.staff_attendance_settings;
  loc record;
  due record;
  row_ public.staff_attendance;
begin
  if me is null or not coalesce(public.is_staff(), false) then
    raise exception 'Only staff can sign in here.';
  end if;
  if p_action not in ('in', 'out') then
    raise exception 'Choose sign in or sign out.';
  end if;
  select * into s from public.staff_attendance_settings where id;
  select * into loc from public.staff_place_of(p_lat, p_lng, p_accuracy);

  if coalesce(s.require_on_site, false) and loc.place in ('away', 'no_location') then
    if loc.place = 'away' then
      raise exception 'You are % m from %. The school only accepts sign-ins at school: try again when you are there.',
        loc.distance_m, loc.site_name;
    end if;
    raise exception 'Your location is needed to sign in. Allow location for this site in your browser and try again.';
  end if;

  select * into row_ from public.staff_attendance where user_id = me and work_date = today for update;

  if p_action = 'in' then
    if row_.id is not null then
      raise exception 'You already signed in today at %.', to_char(row_.signed_in_at at time zone 'Africa/Lagos', 'FMHH12:MI am');
    end if;
    select * into due from public.staff_due_times(me, today);
    insert into public.staff_attendance (user_id, staff_name, work_date, signed_in_at, in_place, in_distance_m, in_accuracy_m,
                                         in_site_id, hours_group, due_in, due_out)
    values (me, public.staff_name_of(me), today, now_at, loc.place, loc.distance_m, loc.accuracy_m, loc.site_id,
            due.hours_group, due.due_in, due.due_out)
    returning * into row_;
    update public.staff_attendance_settings set counting_from = today where id and counting_from is null;
  else
    if row_.id is null then
      raise exception 'You haven''t signed in today. Sign in first; an admin can correct the time if you arrived earlier.';
    end if;
    if row_.signed_out_at is not null then
      -- Signing out again (they came back): the last sign-out counts; the earlier one is kept in the log.
      perform public.staff_attendance_log('signed_out_again', me, today,
        jsonb_build_object('earlier_sign_out', row_.signed_out_at), null);
    end if;
    update public.staff_attendance
       set signed_out_at = now_at, out_place = loc.place, out_distance_m = loc.distance_m,
           out_accuracy_m = loc.accuracy_m, out_site_id = loc.site_id
     where id = row_.id
    returning * into row_;
  end if;

  return jsonb_build_object(
    'action', p_action,
    'at', case when p_action = 'in' then row_.signed_in_at else row_.signed_out_at end,
    'place', loc.place,
    'distance_m', loc.distance_m,
    'site_name', loc.site_name
  );
end;
$$;

-- --------------------------------------------------------------------------------------------------------------
-- Admin corrections

-- Set (or clear) a person's sign-in and sign-out for a day. Both null removes the day. A reason is required.
create or replace function public.staff_attendance_correct(
  p_user uuid, p_day date, p_in timestamptz, p_out timestamptz, p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old public.staff_attendance;
  due record;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can correct staff attendance.';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Say why you are making this correction.';
  end if;
  if p_day is null or p_day > (now() at time zone 'Africa/Lagos')::date then
    raise exception 'Choose a day that has already started.';
  end if;
  if p_user is null or (select role::text from public.profiles where id = p_user) not in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse') then
    raise exception 'Choose a member of staff.';
  end if;
  if p_in is null and p_out is not null then
    raise exception 'Enter the sign-in time as well as the sign-out time.';
  end if;
  if p_out is not null and p_out < p_in then
    raise exception 'The sign-out time must be after the sign-in time.';
  end if;
  if p_in is not null and (p_in at time zone 'Africa/Lagos')::date <> p_day then
    raise exception 'The sign-in time must be on the day you are correcting.';
  end if;
  if p_out is not null and (p_out at time zone 'Africa/Lagos')::date <> p_day then
    raise exception 'The sign-out time must be on the same day.';
  end if;

  select * into old from public.staff_attendance where user_id = p_user and work_date = p_day for update;

  if p_in is null then
    if old.id is null then
      raise exception 'There is nothing to remove for that day.';
    end if;
    delete from public.staff_attendance where id = old.id;
  elsif old.id is null then
    select * into due from public.staff_due_times(p_user, p_day);
    insert into public.staff_attendance (user_id, staff_name, work_date, signed_in_at, in_place, signed_out_at, out_place,
                                         hours_group, due_in, due_out, corrected)
    values (p_user, public.staff_name_of(p_user), p_day, p_in, 'by_admin', p_out,
            case when p_out is null then null else 'by_admin' end, due.hours_group, due.due_in, due.due_out, true);
  else
    update public.staff_attendance
       set signed_in_at = p_in,
           in_place = case when p_in = old.signed_in_at then old.in_place else 'by_admin' end,
           in_distance_m = case when p_in = old.signed_in_at then old.in_distance_m else null end,
           in_accuracy_m = case when p_in = old.signed_in_at then old.in_accuracy_m else null end,
           signed_out_at = p_out,
           out_place = case when p_out is null then null when p_out is not distinct from old.signed_out_at then old.out_place else 'by_admin' end,
           out_distance_m = case when p_out is not distinct from old.signed_out_at then old.out_distance_m else null end,
           out_accuracy_m = case when p_out is not distinct from old.signed_out_at then old.out_accuracy_m else null end,
           corrected = true
     where id = old.id;
  end if;

  perform public.staff_attendance_log('corrected', p_user, p_day,
    jsonb_build_object('from_in', old.signed_in_at, 'from_out', old.signed_out_at, 'to_in', p_in, 'to_out', p_out),
    btrim(p_reason));
end;
$$;

create or replace function public.staff_absence_record(
  p_user uuid, p_from date, p_to date, p_reason text, p_has_document boolean, p_note text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  new_id uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can record staff absences.';
  end if;
  if p_user is null or (select role::text from public.profiles where id = p_user) not in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse') then
    raise exception 'Choose a member of staff.';
  end if;
  if p_from is null or p_to is null or p_to < p_from then
    raise exception 'Choose the first and last day of the absence.';
  end if;
  if exists (
    select 1 from public.staff_absences
    where user_id = p_user and withdrawn_at is null and starts_on <= p_to and ends_on >= p_from
  ) then
    raise exception 'An absence is already recorded for some of these days. Withdraw it first if it is wrong.';
  end if;
  insert into public.staff_absences (user_id, staff_name, starts_on, ends_on, reason, has_document, note, recorded_by, recorded_by_name)
  values (p_user, public.staff_name_of(p_user), p_from, p_to, p_reason, coalesce(p_has_document, false),
          nullif(btrim(coalesce(p_note, '')), ''), auth.uid(), public.staff_name_of(auth.uid()))
  returning id into new_id;
  perform public.staff_attendance_log('absence_recorded', p_user, p_from,
    jsonb_build_object('absence_id', new_id, 'to', p_to, 'reason', p_reason, 'has_document', coalesce(p_has_document, false)),
    nullif(btrim(coalesce(p_note, '')), ''));
  return new_id;
end;
$$;

create or replace function public.staff_absence_withdraw(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.staff_absences;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can withdraw a staff absence.';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Say why you are withdrawing this absence.';
  end if;
  select * into a from public.staff_absences where id = p_id for update;
  if a.id is null or a.withdrawn_at is not null then
    raise exception 'That absence was not found, or it was already withdrawn.';
  end if;
  update public.staff_absences
     set withdrawn_at = now(), withdrawn_by_name = public.staff_name_of(auth.uid()), withdrawn_reason = btrim(p_reason)
   where id = p_id;
  perform public.staff_attendance_log('absence_withdrawn', a.user_id, a.starts_on,
    jsonb_build_object('absence_id', a.id, 'to', a.ends_on, 'reason', a.reason), btrim(p_reason));
end;
$$;

-- --------------------------------------------------------------------------------------------------------------
-- Admin set-up (settings, places, people, closed days), each logged

create or replace function public.staff_attendance_save_settings(
  p_arrive_by time,
  p_teaching_close time, p_teaching_close_friday time,
  p_duty_close time, p_duty_close_friday time,
  p_admin_close time, p_admin_close_friday time,
  p_require_on_site boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old public.staff_attendance_settings;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change staff attendance settings.';
  end if;
  if p_arrive_by is null or p_teaching_close is null or p_teaching_close_friday is null or p_duty_close is null
     or p_duty_close_friday is null or p_admin_close is null or p_admin_close_friday is null then
    raise exception 'Fill in every time.';
  end if;
  if least(p_teaching_close, p_teaching_close_friday, p_duty_close, p_duty_close_friday, p_admin_close, p_admin_close_friday) <= p_arrive_by then
    raise exception 'Closing times must be after the arrival time.';
  end if;
  select * into old from public.staff_attendance_settings where id;
  update public.staff_attendance_settings
     set arrive_by = p_arrive_by, teaching_close = p_teaching_close, teaching_close_friday = p_teaching_close_friday,
         duty_close = p_duty_close, duty_close_friday = p_duty_close_friday, admin_close = p_admin_close,
         admin_close_friday = p_admin_close_friday, require_on_site = coalesce(p_require_on_site, false),
         updated_by = auth.uid(), updated_at = now()
   where id;
  perform public.staff_attendance_log('settings_changed', null, null,
    jsonb_build_object('from', to_jsonb(old) - 'updated_by' - 'updated_at' - 'id',
                       'to', (select to_jsonb(s) - 'updated_by' - 'updated_at' - 'id' from public.staff_attendance_settings s where id)),
    null);
end;
$$;

-- Add (p_id null) or change a sign-in place.
create or replace function public.staff_attendance_save_site(
  p_id uuid, p_name text, p_latitude double precision, p_longitude double precision, p_radius_m integer, p_active boolean
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  old public.staff_attendance_sites;
  out_id uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can set where staff sign in.';
  end if;
  if length(btrim(coalesce(p_name, ''))) < 2 then
    raise exception 'Give the place a name, for example "Main school building".';
  end if;
  if p_latitude is null or p_longitude is null or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'The building''s location is missing or not valid.';
  end if;
  if p_radius_m is null or p_radius_m not between 30 and 2000 then
    raise exception 'The distance from the building must be between 30 and 2,000 metres.';
  end if;
  if p_id is null then
    insert into public.staff_attendance_sites (name, latitude, longitude, radius_m, active)
    values (btrim(p_name), p_latitude, p_longitude, p_radius_m, coalesce(p_active, true))
    returning id into out_id;
  else
    select * into old from public.staff_attendance_sites where id = p_id for update;
    if old.id is null then
      raise exception 'That place was not found.';
    end if;
    update public.staff_attendance_sites
       set name = btrim(p_name), latitude = p_latitude, longitude = p_longitude, radius_m = p_radius_m,
           active = coalesce(p_active, true), updated_at = now()
     where id = p_id
    returning id into out_id;
  end if;
  perform public.staff_attendance_log(case when p_id is null then 'place_added' else 'place_changed' end, null, null,
    jsonb_build_object('place_id', out_id, 'name', btrim(p_name), 'radius_m', p_radius_m, 'active', coalesce(p_active, true),
                       'moved', old.id is not null and (old.latitude <> p_latitude or old.longitude <> p_longitude),
                       'from_radius_m', old.radius_m),
    null);
  return out_id;
end;
$$;

create or replace function public.staff_attendance_set_person(p_user uuid, p_hours_group text, p_expected boolean)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old record;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change who signs in.';
  end if;
  if p_user is null or (select role::text from public.profiles where id = p_user) not in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse') then
    raise exception 'Choose a member of staff.';
  end if;
  if p_hours_group not in ('teaching', 'duty', 'admin') then
    raise exception 'Choose teaching staff, staff on duty or admin staff.';
  end if;
  select hours_group, expected into old from public.staff_attendance_people where user_id = p_user;
  insert into public.staff_attendance_people (user_id, hours_group, expected, updated_by, updated_at)
  values (p_user, p_hours_group, coalesce(p_expected, true), auth.uid(), now())
  on conflict (user_id) do update
    set hours_group = excluded.hours_group, expected = excluded.expected, updated_by = excluded.updated_by, updated_at = now();
  if old is null or old.hours_group is distinct from p_hours_group or old.expected is distinct from coalesce(p_expected, true) then
    perform public.staff_attendance_log('person_changed', p_user, null,
      jsonb_build_object('from_group', old.hours_group, 'to_group', p_hours_group,
                         'from_expected', old.expected, 'to_expected', coalesce(p_expected, true)),
      null);
  end if;
end;
$$;

-- Mark a day closed (p_reason set) or open again (p_reason null).
create or replace function public.staff_attendance_set_closed_day(p_day date, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can mark days the school is closed.';
  end if;
  if p_day is null then
    raise exception 'Choose the day.';
  end if;
  if p_reason is null then
    delete from public.staff_attendance_closed_days where day = p_day;
    if found then
      perform public.staff_attendance_log('closed_day_removed', null, p_day, '{}'::jsonb, null);
    end if;
    return;
  end if;
  if length(btrim(p_reason)) < 2 then
    raise exception 'Say why the school is closed, for example "Public holiday".';
  end if;
  insert into public.staff_attendance_closed_days (day, reason) values (p_day, btrim(p_reason))
  on conflict (day) do update set reason = excluded.reason;
  perform public.staff_attendance_log('closed_day_added', null, p_day, '{}'::jsonb, btrim(p_reason));
end;
$$;

-- --------------------------------------------------------------------------------------------------------------
-- Row level security: reads only; every write goes through the functions above.

alter table public.staff_attendance_settings enable row level security;
alter table public.staff_attendance_sites enable row level security;
alter table public.staff_attendance_people enable row level security;
alter table public.staff_attendance enable row level security;
alter table public.staff_absences enable row level security;
alter table public.staff_attendance_closed_days enable row level security;
alter table public.staff_attendance_events enable row level security;

drop policy if exists staff_attendance_settings_staff_select on public.staff_attendance_settings;
create policy staff_attendance_settings_staff_select on public.staff_attendance_settings
  for select to authenticated using (coalesce(public.is_staff(), false));

drop policy if exists staff_attendance_sites_staff_select on public.staff_attendance_sites;
create policy staff_attendance_sites_staff_select on public.staff_attendance_sites
  for select to authenticated using (coalesce(public.is_staff(), false));

drop policy if exists staff_attendance_closed_days_staff_select on public.staff_attendance_closed_days;
create policy staff_attendance_closed_days_staff_select on public.staff_attendance_closed_days
  for select to authenticated using (coalesce(public.is_staff(), false));

drop policy if exists staff_attendance_people_select on public.staff_attendance_people;
create policy staff_attendance_people_select on public.staff_attendance_people
  for select to authenticated
  using (coalesce(public.is_admin(), false) or (user_id = auth.uid() and coalesce(public.is_staff(), false)));

drop policy if exists staff_attendance_select on public.staff_attendance;
create policy staff_attendance_select on public.staff_attendance
  for select to authenticated
  using (coalesce(public.is_admin(), false) or (user_id = auth.uid() and coalesce(public.is_staff(), false)));

drop policy if exists staff_absences_select on public.staff_absences;
create policy staff_absences_select on public.staff_absences
  for select to authenticated
  using (coalesce(public.is_admin(), false) or (user_id = auth.uid() and coalesce(public.is_staff(), false)));

drop policy if exists staff_attendance_events_admin_select on public.staff_attendance_events;
create policy staff_attendance_events_admin_select on public.staff_attendance_events
  for select to authenticated using (coalesce(public.is_admin(), false));

revoke all on public.staff_attendance_settings, public.staff_attendance_sites, public.staff_attendance_people,
  public.staff_attendance, public.staff_absences, public.staff_attendance_closed_days, public.staff_attendance_events
  from anon;
revoke insert, update, delete, truncate on public.staff_attendance_settings, public.staff_attendance_sites,
  public.staff_attendance_people, public.staff_attendance, public.staff_absences, public.staff_attendance_closed_days,
  public.staff_attendance_events
  from authenticated;
grant select on public.staff_attendance_settings, public.staff_attendance_sites, public.staff_attendance_people,
  public.staff_attendance, public.staff_absences, public.staff_attendance_closed_days, public.staff_attendance_events
  to authenticated;

-- Functions: helpers are internal; the app calls the rest.
revoke all on function public.staff_distance_m(double precision, double precision, double precision, double precision) from public, anon;
revoke all on function public.staff_hours_group(uuid) from public, anon, authenticated;
revoke all on function public.staff_name_of(uuid) from public, anon, authenticated;
revoke all on function public.staff_due_times(uuid, date) from public, anon, authenticated;
revoke all on function public.staff_place_of(double precision, double precision, double precision) from public, anon, authenticated;
revoke all on function public.staff_attendance_log(text, uuid, date, jsonb, text) from public, anon, authenticated;

revoke all on function public.staff_sign(text, double precision, double precision, double precision) from public, anon;
revoke all on function public.staff_attendance_correct(uuid, date, timestamptz, timestamptz, text) from public, anon;
revoke all on function public.staff_absence_record(uuid, date, date, text, boolean, text) from public, anon;
revoke all on function public.staff_absence_withdraw(uuid, text) from public, anon;
revoke all on function public.staff_attendance_save_settings(time, time, time, time, time, time, time, boolean) from public, anon;
revoke all on function public.staff_attendance_save_site(uuid, text, double precision, double precision, integer, boolean) from public, anon;
revoke all on function public.staff_attendance_set_person(uuid, text, boolean) from public, anon;
revoke all on function public.staff_attendance_set_closed_day(date, text) from public, anon;
grant execute on function public.staff_sign(text, double precision, double precision, double precision) to authenticated;
grant execute on function public.staff_attendance_correct(uuid, date, timestamptz, timestamptz, text) to authenticated;
grant execute on function public.staff_absence_record(uuid, date, date, text, boolean, text) to authenticated;
grant execute on function public.staff_absence_withdraw(uuid, text) to authenticated;
grant execute on function public.staff_attendance_save_settings(time, time, time, time, time, time, time, boolean) to authenticated;
grant execute on function public.staff_attendance_save_site(uuid, text, double precision, double precision, integer, boolean) to authenticated;
grant execute on function public.staff_attendance_set_person(uuid, text, boolean) to authenticated;
grant execute on function public.staff_attendance_set_closed_day(date, text) to authenticated;
