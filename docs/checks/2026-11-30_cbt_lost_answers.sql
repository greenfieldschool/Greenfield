-- Read-only check: which CBT attempts look like they lost answers (scores like 2/60 when the learner answered more)?
-- It only reads (two SELECT queries; nothing is changed). Works before and after 20261130_exam_resilience.sql.
-- The Supabase SQL editor shows only the last result, so run each query on its own: select all of query 1 and press
-- Run, copy the result, then do the same with query 2.
--
-- Why answers were lost (found 30 Nov 2026, fixed by the new exam page + 20261130_exam_resilience.sql):
--   * The old exam page sent each answer on its own. When a send failed (network blip, power cut), it showed
--     "Not saved" until the next answer saved, then "Saved" again, and never sent the failed answer again.
--   * A change made while that question's previous send was still on its way was dropped, so a slow connection
--     kept an older choice or half a typed word.
--   * A cut-off of 45+ seconds locked the exam and reloaded the page; answers not yet sent were lost from the page.
--   * While locked, the school refuses answers, so anything sent in that moment was lost too.
-- The school can only see answers that reached it. "Answered" below counts those, so a learner who answered 40
-- questions but whose answers never arrived shows few answers. Signs that it happened:
--   * few answers saved, but a long time on the exam page after the last saved answer ("minutes after last answer"),
--   * cut-offs (power or network) during the exam,
--   * most of the time limit used.
-- "minutes_used" is only a rough guide for attempts handed in before 20261130: a learner's own Submit didn't add the
-- last stretch of time (so it reads too low), and a school hand-in counted all the time after the learner went quiet
-- (so it can read hours or days). "minutes_after_last_answer" uses the start when nothing was saved, and the last
-- check-in, so it is the better sign.
-- Also listed: answers that belong to a different paper from the session's (the session's paper was changed after
-- learners sat it), which can never be marked right.

-- 1. The answer: how many handed-in attempts look affected, in all (first row, paper = 'ALL SESSIONS') and by
--    session, worst first.
with base as (
  with q as (
    select test_id, count(*) filter (where active)::int as questions
    from public.exam_questions
    group by test_id
  ), ans as (
    select x.attempt_id,
           count(*) filter (where qq.active and coalesce(btrim(x.answer->>'value'), '') <> '')::int as answered,
           count(*) filter (where qq.test_id is distinct from s.test_id)::int as on_other_paper,
           -- created_at, not updated_at: marking at hand-in changes updated_at on every answer.
           max(x.created_at) as last_answer_at
    from public.exam_attempt_answers x
    join public.exam_attempts a on a.id = x.attempt_id
    join public.exam_test_sessions s on s.id = a.session_id
    left join public.exam_questions qq on qq.id = x.question_id
    group by x.attempt_id
  ), ev as (
    select e.attempt_id,
           count(*) filter (where (e.event_type = 'lock' and e.event_data->>'reason' = 'interrupted') or e.event_type = 'interrupted')::int as cut_offs,
           count(*) filter (where e.event_type = 'lock' and e.event_data->>'reason' <> 'interrupted')::int as other_locks,
           (array_agg(e.event_type order by e.created_at desc)
              filter (where e.event_type in ('submit', 'time_up', 'handed_in_by_school', 'reopened')))[1] as handed_in_how
    from public.exam_malpractice_events e
    group by e.attempt_id
  )
  select
    a.id as attempt_id,
    s.id as session_id,
    t.name as paper,
    c.name as class,
    st.admission_number,
    st.first_name || ' ' || st.last_name as learner,
    coalesce(q.questions, 0) as questions,
    coalesce(ans.answered, 0) as answered,
    coalesce(ans.on_other_paper, 0) as answers_on_other_paper,
    a.obtained_marks,
    a.max_marks,
    round(coalesce(a.used_seconds, 0) / 60.0) as minutes_used,
    t.duration_minutes as time_limit,
    greatest(0, round(extract(epoch from (coalesce(a.last_seen_at, a.submitted_at) - coalesce(ans.last_answer_at, a.started_at))) / 60.0)) as minutes_after_last_answer,
    coalesce(ev.cut_offs, 0) as cut_offs,
    coalesce(ev.other_locks, 0) as other_locks,
    ev.handed_in_how,
    a.started_at,
    a.submitted_at,
    s.results_released_at is not null as results_released,
    -- Fewer than half the questions have a saved answer …
    (coalesce(q.questions, 0) > 0 and coalesce(ans.answered, 0) * 2 < q.questions) as few_answers,
    -- … and there is a sign the learner was still working: cut off, 10+ minutes on the page after the last saved
    -- answer, or 60%+ of the time used.
    (coalesce(q.questions, 0) > 0 and coalesce(ans.answered, 0) * 2 < q.questions and (
       coalesce(ev.cut_offs, 0) > 0
       or extract(epoch from (coalesce(a.last_seen_at, a.submitted_at) - coalesce(ans.last_answer_at, a.started_at))) >= 600
       or (t.duration_minutes > 0 and coalesce(a.used_seconds, 0) >= t.duration_minutes * 60 * 0.6)
    )) or coalesce(ans.on_other_paper, 0) > 0 as likely_lost
  from public.exam_attempts a
  join public.exam_test_sessions s on s.id = a.session_id
  join public.exam_tests t on t.id = s.test_id
  join public.students st on st.id = a.student_id
  left join public.classes c on c.id = s.class_id
  left join q on q.test_id = s.test_id
  left join ans on ans.attempt_id = a.id
  left join ev on ev.attempt_id = a.id
  where a.submitted_at is not null
)
select coalesce(paper, 'ALL SESSIONS') as paper, class, session_id,
       count(*) as handed_in,
       count(*) filter (where few_answers) as fewer_than_half_answered,
       count(*) filter (where likely_lost) as likely_lost,
       count(*) filter (where answers_on_other_paper > 0) as answers_on_another_paper,
       count(*) filter (where likely_lost and results_released) as likely_lost_results_released,
       round(avg(answered)) as average_answered,
       max(questions) as questions,
       min(started_at) as first_started
from base
group by grouping sets ((), (paper, class, session_id))
having grouping(paper) = 1 or count(*) filter (where likely_lost) > 0
order by grouping(paper) desc, count(*) filter (where likely_lost) desc, min(started_at) desc;

-- 2. The learners who look affected (most recent first, up to 500).
with base as (
  with q as (
    select test_id, count(*) filter (where active)::int as questions
    from public.exam_questions
    group by test_id
  ), ans as (
    select x.attempt_id,
           count(*) filter (where qq.active and coalesce(btrim(x.answer->>'value'), '') <> '')::int as answered,
           count(*) filter (where qq.test_id is distinct from s.test_id)::int as on_other_paper,
           -- created_at, not updated_at: marking at hand-in changes updated_at on every answer.
           max(x.created_at) as last_answer_at
    from public.exam_attempt_answers x
    join public.exam_attempts a on a.id = x.attempt_id
    join public.exam_test_sessions s on s.id = a.session_id
    left join public.exam_questions qq on qq.id = x.question_id
    group by x.attempt_id
  ), ev as (
    select e.attempt_id,
           count(*) filter (where (e.event_type = 'lock' and e.event_data->>'reason' = 'interrupted') or e.event_type = 'interrupted')::int as cut_offs,
           count(*) filter (where e.event_type = 'lock' and e.event_data->>'reason' <> 'interrupted')::int as other_locks,
           (array_agg(e.event_type order by e.created_at desc)
              filter (where e.event_type in ('submit', 'time_up', 'handed_in_by_school', 'reopened')))[1] as handed_in_how
    from public.exam_malpractice_events e
    group by e.attempt_id
  )
  select
    a.id as attempt_id,
    s.id as session_id,
    t.name as paper,
    c.name as class,
    st.admission_number,
    st.first_name || ' ' || st.last_name as learner,
    coalesce(q.questions, 0) as questions,
    coalesce(ans.answered, 0) as answered,
    coalesce(ans.on_other_paper, 0) as answers_on_other_paper,
    a.obtained_marks,
    a.max_marks,
    round(coalesce(a.used_seconds, 0) / 60.0) as minutes_used,
    t.duration_minutes as time_limit,
    greatest(0, round(extract(epoch from (coalesce(a.last_seen_at, a.submitted_at) - coalesce(ans.last_answer_at, a.started_at))) / 60.0)) as minutes_after_last_answer,
    coalesce(ev.cut_offs, 0) as cut_offs,
    coalesce(ev.other_locks, 0) as other_locks,
    ev.handed_in_how,
    a.started_at,
    a.submitted_at,
    s.results_released_at is not null as results_released,
    -- Fewer than half the questions have a saved answer …
    (coalesce(q.questions, 0) > 0 and coalesce(ans.answered, 0) * 2 < q.questions) as few_answers,
    -- … and there is a sign the learner was still working: cut off, 10+ minutes on the page after the last saved
    -- answer, or 60%+ of the time used.
    (coalesce(q.questions, 0) > 0 and coalesce(ans.answered, 0) * 2 < q.questions and (
       coalesce(ev.cut_offs, 0) > 0
       or extract(epoch from (coalesce(a.last_seen_at, a.submitted_at) - coalesce(ans.last_answer_at, a.started_at))) >= 600
       or (t.duration_minutes > 0 and coalesce(a.used_seconds, 0) >= t.duration_minutes * 60 * 0.6)
    )) or coalesce(ans.on_other_paper, 0) > 0 as likely_lost
  from public.exam_attempts a
  join public.exam_test_sessions s on s.id = a.session_id
  join public.exam_tests t on t.id = s.test_id
  join public.students st on st.id = a.student_id
  left join public.classes c on c.id = s.class_id
  left join q on q.test_id = s.test_id
  left join ans on ans.attempt_id = a.id
  left join ev on ev.attempt_id = a.id
  where a.submitted_at is not null
)
select paper, class, admission_number, learner, answered || ' of ' || questions as answered_of,
       obtained_marks || ' / ' || max_marks as score, minutes_used, time_limit, minutes_after_last_answer,
       cut_offs, other_locks, handed_in_how, answers_on_other_paper, results_released, submitted_at, attempt_id
from base
where likely_lost
order by submitted_at desc
limit 500;
