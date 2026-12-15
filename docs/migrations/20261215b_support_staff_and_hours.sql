-- Support staff (clerk, security, cleaner), their hours, and signing in only inside the compound (15 Dec 2026).
-- Run AFTER 20261215_support_staff_roles.sql. Safe to run twice.
--
-- 1. is_support_staff() / is_any_staff(). Support staff are NOT in is_staff(), so every existing rule keeps them out
--    of learners, classes, results, money and messages. Only staff attendance uses is_any_staff().
-- 2. Hours (decided by the school, 15 Dec 2026):
--      cleaners  arrive by 6:45 am, close 5:00 pm (Friday too)
--      security  arrive by 6:30 am, close 6:00 pm (Friday too)
--      clerks    office staff hours (arrive by 7:15 am, close 5:00 pm, Friday 3:00 pm)
--    Two new hours groups, 'cleaner' and 'security', each with its own arrival time (the other groups keep the
--    school's arrive_by). New people get their group from their role; an admin can still change it per person.
-- 3. Signing in and out is accepted only inside the compound (the school decided; the old "require on site" switch
--    is now always on). A reading too imprecise to tell (worse than 100 m) is refused with advice, and the extra
--    allowance for a phone's wobble is cut from 50 m to 20 m. Admin corrections (with a reason) stay the way to
--    record a day for someone whose phone can't get a location.

-- 1. Who is support staff ---------------------------------------------------------------------------------------

create or replace function public.is_support_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role::text in ('clerk', 'security', 'cleaner')
  );
$$;

create or replace function public.is_any_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_staff(), false) or coalesce(public.is_support_staff(), false);
$$;

revoke all on function public.is_support_staff() from public, anon;
revoke all on function public.is_any_staff() from public, anon;
grant execute on function public.is_support_staff() to authenticated;
grant execute on function public.is_any_staff() to authenticated;

-- 2. Hours groups --------------------------------------------------------------------------------------------------

alter table public.staff_attendance_settings add column if not exists cleaner_arrive time not null default '06:45';
alter table public.staff_attendance_settings add column if not exists cleaner_close time not null default '17:00';
alter table public.staff_attendance_settings add column if not exists cleaner_close_friday time not null default '17:00';
alter table public.staff_attendance_settings add column if not exists security_arrive time not null default '06:30';
alter table public.staff_attendance_settings add column if not exists security_close time not null default '18:00';
alter table public.staff_attendance_settings add column if not exists security_close_friday time not null default '18:00';

alter table public.staff_attendance_people drop constraint if exists staff_attendance_people_hours_group_check;
alter table public.staff_attendance_people
  add constraint staff_attendance_people_hours_group_check
  check (hours_group in ('teaching', 'duty', 'admin', 'cleaner', 'security'));

alter table public.staff_attendance drop constraint if exists staff_attendance_hours_group_check;
alter table public.staff_attendance
  add constraint staff_attendance_hours_group_check
  check (hours_group in ('teaching', 'duty', 'admin', 'cleaner', 'security'));

-- Default group from the role when an admin hasn't set one.
create or replace function public.staff_hours_group(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select hours_group from public.staff_attendance_people where user_id = p_user),
    case (select role::text from public.profiles where id = p_user)
      when 'teacher' then 'teaching'
      when 'cleaner' then 'cleaner'
      when 'security' then 'security'
      else 'admin'
    end
  );
$$;

create or replace function public.staff_due_times(p_user uuid, p_day date, out hours_group text, out due_in time, out due_out time)
returns record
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
  due_in := case hours_group
    when 'cleaner' then s.cleaner_arrive
    when 'security' then s.security_arrive
    else s.arrive_by
  end;
  due_out := case hours_group
    when 'teaching' then case when dow = 5 then s.teaching_close_friday else s.teaching_close end
    when 'duty' then case when dow = 5 then s.duty_close_friday else s.duty_close end
    when 'cleaner' then case when dow = 5 then s.cleaner_close_friday else s.cleaner_close end
    when 'security' then case when dow = 5 then s.security_close_friday else s.security_close end
    else case when dow = 5 then s.admin_close_friday else s.admin_close end
  end;
end;
$$;

-- Admins change the cleaner and security hours here (the other groups keep staff_attendance_save_settings).
create or replace function public.staff_attendance_save_group_hours(
  p_group text, p_arrive time, p_close time, p_close_friday time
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
  if p_group not in ('cleaner', 'security') then
    raise exception 'Choose cleaners or security.';
  end if;
  if p_arrive is null or p_close is null or p_close_friday is null then
    raise exception 'Fill in every time.';
  end if;
  if least(p_close, p_close_friday) <= p_arrive then
    raise exception 'Closing times must be after the arrival time.';
  end if;
  select * into old from public.staff_attendance_settings where id;
  if p_group = 'cleaner' then
    update public.staff_attendance_settings
       set cleaner_arrive = p_arrive, cleaner_close = p_close, cleaner_close_friday = p_close_friday,
           updated_by = auth.uid(), updated_at = now()
     where id;
  else
    update public.staff_attendance_settings
       set security_arrive = p_arrive, security_close = p_close, security_close_friday = p_close_friday,
           updated_by = auth.uid(), updated_at = now()
     where id;
  end if;
  perform public.staff_attendance_log('settings_changed', null, null,
    jsonb_build_object('group', p_group,
                       'from', to_jsonb(old) - 'updated_by' - 'updated_at' - 'id',
                       'to', (select to_jsonb(s) - 'updated_by' - 'updated_at' - 'id' from public.staff_attendance_settings s where id)),
    null);
end;
$$;

revoke all on function public.staff_attendance_save_group_hours(text, time, time, time) from public, anon;
grant execute on function public.staff_attendance_save_group_hours(text, time, time, time) to authenticated;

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
  if p_user is null or (select role::text from public.profiles where id = p_user)
       not in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse', 'clerk', 'security', 'cleaner') then
    raise exception 'Choose a member of staff.';
  end if;
  if p_hours_group not in ('teaching', 'duty', 'admin', 'cleaner', 'security') then
    raise exception 'Choose teaching staff, staff on duty, admin staff, cleaners or security.';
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

-- Corrections and absences: support staff count as staff too (only the role list changes).
create or replace function public.staff_attendance_correct(p_user uuid, p_day date, p_in timestamptz, p_out timestamptz, p_reason text)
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
  if p_user is null or (select role::text from public.profiles where id = p_user)
       not in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse', 'clerk', 'security', 'cleaner') then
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

create or replace function public.staff_absence_record(p_user uuid, p_from date, p_to date, p_reason text, p_has_document boolean, p_note text)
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
  if p_user is null or (select role::text from public.profiles where id = p_user)
       not in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse', 'clerk', 'security', 'cleaner') then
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

-- 3. Where you can sign ----------------------------------------------------------------------------------------------

create or replace function public.staff_place_of(
  p_lat double precision, p_lng double precision, p_accuracy double precision,
  out place text, out distance_m integer, out accuracy_m integer, out site_id uuid, out site_name text
)
returns record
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
  -- A phone's reading wobbles: allow up to 20 m of its stated accuracy on top of the radius, never more.
  place := case when best.d <= best.radius_m + least(coalesce(p_accuracy, 0), 20) then 'on_site' else 'away' end;
end;
$$;

update public.staff_attendance_settings set require_on_site = true where id and not require_on_site;

create or replace function public.staff_sign(p_action text, p_lat double precision default null,
                                             p_lng double precision default null, p_accuracy double precision default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  now_at timestamptz := now();
  today date := (now() at time zone 'Africa/Lagos')::date;
  loc record;
  due record;
  row_ public.staff_attendance;
begin
  if me is null or not coalesce(public.is_any_staff(), false) then
    raise exception 'Only staff can sign in here.';
  end if;
  if p_action not in ('in', 'out') then
    raise exception 'Choose sign in or sign out.';
  end if;
  select * into loc from public.staff_place_of(p_lat, p_lng, p_accuracy);

  -- Only inside the compound (school decision, 15 Dec 2026). 'not_checked' means no building is set yet.
  if loc.place = 'no_location' then
    raise exception 'Your location is needed to sign in or out. Allow location for this site in your browser and try again. If your phone can''t get a location, ask an admin to record your time.';
  end if;
  if loc.place = 'away' then
    if coalesce(loc.accuracy_m, 0) > 100 then
      raise exception 'Your phone can''t tell exactly where you are (to within % m). Turn on precise location or GPS, step outside the building for a moment and try again.',
        loc.accuracy_m;
    end if;
    raise exception 'You are % m from %. You can only sign in and out inside the school compound.',
      loc.distance_m, loc.site_name;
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

-- 4. Support staff read their own records, the settings, buildings and closed days ------------------------------

drop policy if exists staff_absences_select on public.staff_absences;
create policy staff_absences_select on public.staff_absences
  for select to authenticated
  using (coalesce(public.is_admin(), false) or (user_id = auth.uid() and coalesce(public.is_any_staff(), false)));

drop policy if exists staff_attendance_select on public.staff_attendance;
create policy staff_attendance_select on public.staff_attendance
  for select to authenticated
  using (coalesce(public.is_admin(), false) or (user_id = auth.uid() and coalesce(public.is_any_staff(), false)));

drop policy if exists staff_attendance_people_select on public.staff_attendance_people;
create policy staff_attendance_people_select on public.staff_attendance_people
  for select to authenticated
  using (coalesce(public.is_admin(), false) or (user_id = auth.uid() and coalesce(public.is_any_staff(), false)));

drop policy if exists staff_attendance_closed_days_staff_select on public.staff_attendance_closed_days;
create policy staff_attendance_closed_days_staff_select on public.staff_attendance_closed_days
  for select to authenticated using (coalesce(public.is_any_staff(), false));

drop policy if exists staff_attendance_settings_staff_select on public.staff_attendance_settings;
create policy staff_attendance_settings_staff_select on public.staff_attendance_settings
  for select to authenticated using (coalesce(public.is_any_staff(), false));

drop policy if exists staff_attendance_sites_staff_select on public.staff_attendance_sites;
create policy staff_attendance_sites_staff_select on public.staff_attendance_sites
  for select to authenticated using (coalesce(public.is_any_staff(), false));
