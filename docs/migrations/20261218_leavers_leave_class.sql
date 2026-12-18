-- Learners who have left (graduated, left the school, moved to another school) leave their class.
--
-- Before: only deactivated records (duplicate / test / other) left their class. Graduates and leavers kept
-- class_id, so they still showed on class lists, registers, messaging and every other "class as it is today" list.
-- Now: marking a learner as graduated / left / moved takes them out of their class and remembers the class
-- (class_before_deactivation), the same as deactivated records. Reactivating puts them back.
--
-- Past report cards and result sheets are not affected: they read the term-by-term class history
-- (student_class_terms), and a leaver's rows there are kept, including the row for the term they left in.
--
-- Also: a learner who has left can't be put in a class (reactivate them first), and the 16 leavers still in a
-- class today are taken out (their class is remembered on their record).
--
-- Run AFTER 20261215c_subject_sections.sql. Safe to run twice. The SQL editor may warn about "destructive
-- operations" because triggers are dropped and created again; that is expected.

-- ---------------------------------------------------------------------------------------------------------------

-- 1. Leaving takes the learner out of their class (all reasons, not only inactive).
create or replace function public.deactivate_student(
  p_student uuid,
  p_reason text,
  p_other text default null,
  p_kept uuid default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  k record;
  v_to text;
  v_other text := nullif(trim(coalesce(p_other, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can deactivate pupils';
  end if;
  if p_reason is null or p_reason not in ('duplicate','test_record','left_school','transferred','graduated','other') then
    raise exception 'Choose a reason from the list';
  end if;
  if p_reason = 'other' and v_other is null then
    raise exception 'Type the reason when you choose Other';
  end if;
  if p_reason <> 'other' then
    v_other := null;
  end if;

  select * into s from public.students where id = p_student for update;
  if not found then
    raise exception 'This pupil record no longer exists';
  end if;
  if s.deactivated_at is not null or s.status::text in ('graduated','withdrawn','transferred','inactive') then
    raise exception 'This pupil is already marked as %. Reactivate them first to change the reason.', s.status::text;
  end if;

  if p_reason = 'duplicate' then
    if p_kept is null then
      raise exception 'Choose the record to keep';
    end if;
    if p_kept = p_student then
      raise exception 'Choose a different record to keep';
    end if;
    select * into k from public.students where id = p_kept;
    if not found then
      raise exception 'The record to keep no longer exists';
    end if;
    if k.deactivated_at is not null or k.status::text in ('graduated','withdrawn','transferred','inactive') then
      raise exception 'The record to keep is itself deactivated. Choose the pupil''s current record.';
    end if;
    insert into public.student_guardians (student_id, guardian_id, relationship, is_primary)
    select p_kept, sg.guardian_id, sg.relationship, false
    from public.student_guardians sg
    where sg.student_id = p_student
    on conflict do nothing;
  else
    p_kept := null;
  end if;

  v_to := case p_reason
    when 'left_school' then 'withdrawn'
    when 'transferred' then 'transferred'
    when 'graduated' then 'graduated'
    else 'inactive'
  end;

  perform set_config('app.student_status_change', 'on', true);
  update public.students
     set status = v_to::public.student_status,
         status_before_deactivation = s.status::text,
         class_id = null,
         class_before_deactivation = s.class_id,
         deactivation_reason = p_reason,
         deactivation_note = v_other,
         deactivated_at = now(),
         deactivated_by = auth.uid(),
         duplicate_of = p_kept
   where id = p_student;
  perform set_config('app.student_status_change', 'off', true);

  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, reason_other, kept_student_id, status_from, status_to, done_by, done_by_name)
  values
    (p_student, trim(concat_ws(' ', s.first_name, s.last_name)), s.admission_number, 'deactivated', p_reason, v_other,
     p_kept, s.status::text, v_to, auth.uid(), public.student_log_actor_name());
end;
$$;

revoke all on function public.deactivate_student(uuid, text, text, uuid) from public, anon;
grant execute on function public.deactivate_student(uuid, text, text, uuid) to authenticated;

-- 2. The class history keeps a leaver's row for the term they leave in (they were in that class this term).
--    Only deactivated records (inactive) drop out of the current term, as before.
create or replace function public.students_class_history()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  t uuid := public.current_academic_term_id();
  cur record;
  v_source text;
  v_term_name text;
begin
  if t is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.class_id is not distinct from old.class_id then
    return new;
  end if;
  if tg_op = 'INSERT' and new.class_id is null then
    return new;
  end if;
  -- Leaving the school: the class they were in this term stays in their history.
  if tg_op = 'UPDATE' and new.class_id is null and new.status::text in ('graduated','withdrawn','transferred') then
    return new;
  end if;

  v_source := coalesce(nullif(current_setting('app.class_history_source', true), ''),
                       case when tg_op = 'INSERT' then 'new pupil' else 'class change' end);

  select * into cur from public.student_class_terms where student_id = new.id and academic_term_id = t;

  if public.class_term_closed(t, cur.class_id) or public.class_term_closed(t, new.class_id) then
    if cur.id is not null or new.class_id is not null then
      select name into v_term_name from public.academic_terms where id = t;
      insert into public.student_class_term_log
        (student_id, student_name, academic_term_id, term_name, from_class_id, from_class_name, to_class_id, to_class_name, source, note, done_by, done_by_name)
      values (new.id, trim(concat_ws(' ', new.first_name, new.last_name)), t, v_term_name,
              cur.class_id, cur.class_name, cur.class_id, cur.class_name, v_source,
              'Class changed to ' || coalesce((select name from public.classes where id = new.class_id), 'no class')
                || ', but ' || coalesce(v_term_name, 'this term') || ' is closed (ended or results published), so its record is kept. The new class counts from the next term.',
              auth.uid(), coalesce(public.student_log_actor_name(), 'System'));
    end if;
    return new;
  end if;

  if new.class_id is not null and not exists (select 1 from public.student_class_terms where academic_term_id = t) then
    perform public.snapshot_class_term(t, 'term start');
  end if;

  perform public.write_student_class_term(new.id, t, new.class_id, v_source, null);
  return new;
end;
$$;

revoke all on function public.students_class_history() from public, anon, authenticated;

-- 3. A learner who has left can't be put in a class (reactivate them first).
create or replace function public.students_offroll_no_class()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.class_id is not null
     and new.status::text in ('graduated','withdrawn','transferred','inactive')
     and (tg_op = 'INSERT' or new.class_id is distinct from old.class_id or new.status is distinct from old.status) then
    raise exception 'This learner has left the school, so they can''t be in a class. Reactivate them on their page first.';
  end if;
  return new;
end;
$$;

revoke all on function public.students_offroll_no_class() from public, anon, authenticated;

drop trigger if exists students_offroll_no_class on public.students;
create trigger students_offroll_no_class
  before insert or update of class_id, status on public.students
  for each row execute function public.students_offroll_no_class();

-- 4. Leavers still in a class today leave it; the class is remembered on their record.
--    (The class-history trigger keeps their term rows: see 2.)
update public.students
   set class_before_deactivation = class_id,
       class_id = null
 where status::text in ('graduated','withdrawn','transferred')
   and class_id is not null;
