-- Report card comments: every change logged, and signatures end when comments change (12 Dec 2026).
-- Run AFTER 20261210_result_signing.sql and 20261211_report_card_viewers.sql.
--
--   1. Every change to a class teacher's or Head Teacher's / Principal's comment is written to result_audit_log
--      (comment_added / comment_changed / comment_removed, with the old and new wording). Read by admins and the
--      class's class teachers, as for welfare changes (the existing result_audit_log_select policy; subject
--      teachers only see entries for their own subject, and comments have none).
--   2. The signature trigger also ends signatures when a comment changes after signing: a class teacher's comment
--      ends both signatures (the head signed over it too); a head comment ends only the head's signature.
--   3. result_comment_counts(term, classes): how many learners have each comment, for the Sign results page. Only for
--      classes the caller may view (can_view_class_reports, 20261211).
--
-- The existing report_card_comments_guard (only admins write the head comment) is unchanged. Safe to run twice.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Log comment changes
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.report_card_comments_log()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  v_line text;
  v_old text;
  v_new text;
  v_action text;
begin
  -- An upsert that finds the row fires only the UPDATE path here (AFTER INSERT doesn't run for it), so each change
  -- is logged once.
  r := coalesce(new, old);
  foreach v_line in array array['class_teacher', 'head'] loop
    v_old := case when tg_op = 'INSERT' then null
                  when v_line = 'class_teacher' then nullif(btrim(old.class_teacher_comment), '')
                  else nullif(btrim(old.head_comment), '') end;
    v_new := case when tg_op = 'DELETE' then null
                  when v_line = 'class_teacher' then nullif(btrim(new.class_teacher_comment), '')
                  else nullif(btrim(new.head_comment), '') end;
    if v_old is distinct from v_new then
      v_action := case when v_old is null then 'comment_added' when v_new is null then 'comment_removed' else 'comment_changed' end;
      perform public.log_result_event(
        v_action, r.class_id, null, r.academic_term_id, null, r.student_id, null,
        case when v_line = 'class_teacher' then 'Class teacher''s comment' else 'Head''s comment' end,
        null, null, null,
        jsonb_build_object('line', v_line, 'old', v_old, 'new', v_new)
      );
    end if;
  end loop;
  return null;
end;
$$;

revoke all on function public.report_card_comments_log() from public, anon, authenticated;

drop trigger if exists report_card_comments_log on public.report_card_comments;
create trigger report_card_comments_log
  after insert or update or delete on public.report_card_comments
  for each row execute function public.report_card_comments_log();

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Signatures end when comments change
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.result_signoffs_lapse_on_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  so record;
  v_lines text[];
  v_reason text;
begin
  if new.class_id is null or new.academic_term_id is null then
    return new;
  end if;
  if new.action in ('comment_added', 'comment_changed', 'comment_removed') then
    -- The head signs over the class teacher's comment as well as their own; the class teacher only over theirs.
    v_lines := case when new.detail ->> 'line' = 'head' then array['head'] else array['class_teacher', 'head'] end;
    v_reason := 'Comments changed after signing';
  elsif new.action in (
    'score_added', 'score_changed', 'score_deleted', 'column_added', 'column_changed', 'column_removed',
    'rating_added', 'rating_changed', 'rating_deleted', 'sheet_unlocked', 'correction_approved'
  ) then
    v_lines := array['class_teacher', 'head'];
    v_reason := 'Results changed after signing';
  else
    return new;
  end if;
  for so in
    update public.result_signoffs s
    set ended_at = now(), ended_reason = v_reason, ended_by = null
    where s.class_id = new.class_id and s.academic_term_id = new.academic_term_id and s.ended_at is null
      and s.line = any (v_lines)
    returning s.id, s.class_id, s.class_name, s.academic_term_id, s.line, s.signed_name
  loop
    perform public.log_result_signing('lapsed', (select section from public.classes where id = so.class_id),
      so.class_id, so.class_name, so.academic_term_id, so.id,
      jsonb_build_object('line', so.line, 'signed_by_name', so.signed_name, 'because', new.action, 'what', new.column_label));
  end loop;
  return new;
end;
$$;

revoke all on function public.result_signoffs_lapse_on_change() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Comment counts for Sign results
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.result_comment_counts(p_term uuid, p_classes uuid[])
returns table (class_id uuid, learners integer, class_teacher_done integer, head_done integer)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  v_by_history boolean;
begin
  if p_term is null or p_classes is null then
    return;
  end if;
  -- The same roster rule as class_members_in_term: the class history for the term when the school keeps one.
  v_by_history := exists (select 1 from public.student_class_terms x where x.academic_term_id = p_term);
  return query
    with allowed as (
      select c.id from unnest(p_classes) as c(id) where public.can_view_class_reports(c.id)
    ),
    members as (
      select h.class_id as cid, h.student_id as sid
      from public.student_class_terms h
      join public.students s on s.id = h.student_id
      where v_by_history and h.academic_term_id = p_term and h.class_id in (select id from allowed)
        and s.status::text <> 'inactive'
      union all
      select s.class_id, s.id
      from public.students s
      where not v_by_history and s.class_id in (select id from allowed) and s.status::text <> 'inactive'
    )
    select m.cid,
           count(*)::integer,
           (count(*) filter (where nullif(btrim(rc.class_teacher_comment), '') is not null))::integer,
           (count(*) filter (where nullif(btrim(rc.head_comment), '') is not null))::integer
    from members m
    left join public.report_card_comments rc on rc.student_id = m.sid and rc.academic_term_id = p_term
    group by m.cid;
end;
$$;

revoke all on function public.result_comment_counts(uuid, uuid[]) from public, anon;
grant execute on function public.result_comment_counts(uuid, uuid[]) to authenticated;

notify pgrst, 'reload schema';
