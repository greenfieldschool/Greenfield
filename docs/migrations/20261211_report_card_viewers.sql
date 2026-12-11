-- Who may view a class's report cards (11 Dec 2026). Run AFTER 20261210_result_signing.sql.
--
-- The school decided that, besides admins and the class teacher, these teachers may VIEW (never change) a class's
-- report cards, certificates and published results:
--   * the class's Head Teacher / Principal (result_signatories), so they see what they sign;
--   * every teacher who teaches a subject in the class (teacher_subject_assignments).
-- Nothing here lets anyone change scores, comments, welfare, signatures or publishing: those keep their own rules.
--
--   1. report_viewer_class_ids(): the classes the signed-in teacher may view (class teacher, subject teacher or signer).
--   2. can_view_class_reports(class): admins, or a teacher with the class in that list. The website checks this
--      before showing a report card built on the server.
--   3. can_view_published_results(class) and the Published results archive follow the same list for teachers
--      (front desk still sees every class, as before).
--   4. Signatures given on Sign results can be read by the same teachers, so they print on what they view.
--
-- Safe to run twice. The Supabase editor may warn about "destructive operations": that is the policies being
-- replaced (drop policy if exists). No data is changed.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Classes a teacher may view
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.report_viewer_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() = 'teacher' then coalesce((
    select array_agg(distinct x.class_id)
    from (
      select tca.class_id from public.teacher_class_assignments tca where tca.teacher_id = auth.uid() and tca.active = true
      union
      select tsa.class_id from public.teacher_subject_assignments tsa where tsa.teacher_id = auth.uid() and tsa.active = true
      union
      select rs.class_id from public.result_signatories rs where rs.user_id = auth.uid()
    ) x
    where x.class_id is not null
  ), '{}'::uuid[]) else '{}'::uuid[] end;
$$;

revoke all on function public.report_viewer_class_ids() from public, anon;
grant execute on function public.report_viewer_class_ids() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. May this person view the class's report cards?
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.can_view_class_reports(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (p_class is not null and p_class = any (public.report_viewer_class_ids()));
$$;

revoke all on function public.can_view_class_reports(uuid) from public, anon;
grant execute on function public.can_view_class_reports(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Published results archive
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.can_view_published_results(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or coalesce(public.current_role() = 'front_desk', false)
    or (p_class is not null and p_class = any (public.report_viewer_class_ids()));
$$;

revoke all on function public.can_view_published_results(uuid) from public, anon;
grant execute on function public.can_view_published_results(uuid) to authenticated;

-- Same rule, written so the checks that don't depend on the row run once per query, not once per row.
drop policy if exists published_results_select on public.published_results;
create policy published_results_select
  on public.published_results
  for select
  to authenticated
  using (
    (select coalesce(public.is_admin(), false))
    or (select public.current_role()) = 'front_desk'
    or class_id = any ((select public.report_viewer_class_ids())::uuid[])
  );

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Signatures print for the same teachers
-- ---------------------------------------------------------------------------------------------------------------

drop policy if exists result_signoffs_select on public.result_signoffs;
create policy result_signoffs_select
  on public.result_signoffs
  for select
  to authenticated
  using (
    (select coalesce(public.is_admin(), false))
    or (select public.current_role()) = 'front_desk'
    or class_id = any ((select public.report_viewer_class_ids())::uuid[])
    or signed_by = (select auth.uid())
  );

notify pgrst, 'reload schema';
