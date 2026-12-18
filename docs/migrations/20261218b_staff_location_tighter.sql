-- Sign-ins must come from a sharp location reading (school request, 18 Dec 2026).
--
-- Since 15 Dec, sign-ins outside the compound are refused. But a phone that can only tell where it is to within
-- 100-200 m could still be accepted, and 7 sign-ins were 106-143 m from the building. Now:
--   * a reading is accepted only when the phone knows where it is to within 50 m (the page waits a few seconds for
--     a sharp reading first), otherwise the person is asked to turn on precise location and step outside;
--   * the check lives in one place, school_place_checked(), used by staff sign-in and the learner gate register.
-- The distance that counts as "at school" is still set per building by an admin (Staff attendance > Settings);
-- the settings page now has "Check this spot" to walk the compound and set it.
--
-- Run AFTER 20261218_leavers_leave_class.sql. Safe to run twice.

-- ---------------------------------------------------------------------------------------------------------------

-- Where a reading is, checked against the school's rules; raises a plain message when it can't be accepted.
-- 'not_checked' (no building set up yet) is still accepted, as before.
create or replace function public.school_place_checked(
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
  loc record;
begin
  select * into loc from public.staff_place_of(p_lat, p_lng, p_accuracy);
  place := loc.place;
  distance_m := loc.distance_m;
  accuracy_m := loc.accuracy_m;
  site_id := loc.site_id;
  site_name := loc.site_name;

  if place = 'no_location' then
    raise exception 'The location is needed to sign in or out. Allow location for this site in the browser and try again. If the phone can''t get a location, ask an admin to record the time.';
  end if;
  if place in ('on_site', 'away') and (accuracy_m is null or accuracy_m > 50) then
    raise exception 'The phone can only tell where it is to within % m; the school needs 50 m or better. Turn on precise location (GPS), step outside the building for a moment and try again.',
      coalesce(accuracy_m::text, 'an unknown number of');
  end if;
  if place = 'away' then
    raise exception 'This phone is % m from %. Signing in and out only works inside the school compound.',
      distance_m, site_name;
  end if;
end;
$$;

revoke all on function public.school_place_checked(double precision, double precision, double precision) from public, anon, authenticated;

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
  -- Only inside the compound, from a sharp reading (refuses with a message otherwise).
  select * into loc from public.school_place_checked(p_lat, p_lng, p_accuracy);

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

revoke all on function public.staff_sign(text, double precision, double precision, double precision) from public, anon;
grant execute on function public.staff_sign(text, double precision, double precision, double precision) to authenticated;
