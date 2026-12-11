-- Results and certificates by section, who signs them, and e-signatures (10 Dec 2026).
-- Run AFTER 20261103_staff_signatures.sql, 20261023_result_audit.sql and 20261106_published_results_archive.sql.
--
-- What the school asked for:
--   * Report cards show the learner's scores and averages, with class positions switched off unless the school
--     turns them on, per section.
--   * Certificates go to the "Overall Best in Class" and "Second Overall Best in Class" (how many places, and which
--     kinds of certificate, are chosen per section). Best in subject stays as it is.
--   * A Head Teacher (Nursery and Primary), a Junior Secondary Principal and a Senior Secondary Principal, each
--     assigned to classes by an admin, sign their classes' report cards and certificates. Class teachers sign their
--     own classes. Each person signs a whole class and term with one click; nobody signs pupil by pupil.
--
-- What it adds:
--   1. classes.section: nursery_primary, junior_secondary or senior_secondary. Filled in from the class's level and
--      name (JSS… = junior, SS…/SSS… = senior); an admin can move a secondary class between junior and senior.
--   2. result_section_settings: one row per section (show positions, how many top places, which certificates, the
--      title printed under the head's signature, whether saved signatures are printed). Changed only by admins
--      through set_result_section_settings(), and every change is logged.
--   3. result_signatories: who signs as Head Teacher / Principal for each class (one person per class). Changed only
--      by admins through set_class_signatories(); logged.
--   4. result_signoffs: a signature put on one class's results for one term (class teacher line or head line). It
--      keeps its own copy of the signature picture, the name and the title, so changing a profile signature later
--      never changes results already signed. Made only through sign_class_results(), which checks that the person
--      holds that line for the class, has saved a signature, and that the results are final (every subject sheet
--      submitted, or the results published). If results change after signing (an unlock, an approved correction, a
--      score, column or welfare rating changed), the signature lapses automatically and must be given again.
--   5. result_signing_log: every settings change, assignment, signature, withdrawal and lapse, with who and when.
--      Admins read it; nobody writes it except these functions.
--   6. Saved signatures (staff_signatures) become private: only their owner can read them. Until now every staff
--      account could read every saved signature through the database. Printing now uses the copy kept on each
--      sign-off.
--
-- Nothing here changes who can see or edit scores, report cards or comments.
-- Safe to run twice. The Supabase editor may warn about "destructive operations": that is the policies and
-- triggers below being replaced (drop … if exists). No data is deleted.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Sections
-- ---------------------------------------------------------------------------------------------------------------

-- The section a class belongs to, worked out from its level and name. "JSS 1", "jss1" → junior; "SS 1", "SSS1",
-- "S.S.S 2", "Senior 1" → senior; any other secondary class → junior (an admin can change it).
create or replace function public.class_section_for(p_level public.school_level, p_name text)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when p_level = 'secondary' then
      case when regexp_replace(lower(coalesce(p_name, '')), '[^a-z0-9]', '', 'g') ~ '^(ss|senior)' then 'senior_secondary'
           else 'junior_secondary' end
    else 'nursery_primary'
  end;
$$;

alter table public.classes add column if not exists section text;

update public.classes set section = public.class_section_for(level, name) where section is null;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'classes_section_check') then
    alter table public.classes add constraint classes_section_check
      check (section in ('nursery_primary', 'junior_secondary', 'senior_secondary'));
  end if;
end $$;

alter table public.classes alter column section set not null;

-- New classes get a section from their level and name; a class whose level changes gets one that fits the level.
-- An admin's choice between junior and senior for a secondary class is kept.
create or replace function public.classes_section_follows_level()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.section is null
     or (new.level <> 'secondary' and new.section <> 'nursery_primary')
     or (new.level = 'secondary' and new.section = 'nursery_primary') then
    new.section := public.class_section_for(new.level, new.name);
  end if;
  return new;
end;
$$;

drop trigger if exists classes_section_follows_level on public.classes;
create trigger classes_section_follows_level
  before insert or update of level, name, section on public.classes
  for each row execute function public.classes_section_follows_level();

-- ---------------------------------------------------------------------------------------------------------------
-- 2. The log (written only by the functions below)
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_signing_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor_id uuid references auth.users(id) on delete set null,
  actor_name text,
  event text not null check (event in (
    'settings_changed', 'signatory_set', 'signatory_removed', 'section_changed', 'signed', 'withdrawn', 'lapsed'
  )),
  section text,
  class_id uuid references public.classes(id) on delete set null,
  class_name text,
  academic_term_id uuid references public.academic_terms(id) on delete set null,
  signoff_id uuid,
  detail jsonb
);

create index if not exists result_signing_log_at_idx on public.result_signing_log(at desc);

alter table public.result_signing_log enable row level security;

drop policy if exists result_signing_log_admin_select on public.result_signing_log;
create policy result_signing_log_admin_select
  on public.result_signing_log
  for select
  to authenticated
  using ((select coalesce(public.is_admin(), false)));

revoke insert, update, delete, truncate on public.result_signing_log from anon, authenticated;
revoke all on public.result_signing_log from anon;

-- Internal: one log line with the signed-in person's name as it is now.
create or replace function public.log_result_signing(
  p_event text,
  p_section text default null,
  p_class uuid default null,
  p_class_name text default null,
  p_term uuid default null,
  p_signoff uuid default null,
  p_detail jsonb default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  who uuid := auth.uid();
  who_name text;
begin
  if who is not null then
    select coalesce(p.full_name, p.email) into who_name from public.profiles p where p.id = who;
  end if;
  insert into public.result_signing_log (actor_id, actor_name, event, section, class_id, class_name, academic_term_id, signoff_id, detail)
  values (who, coalesce(who_name, case when who is null then 'System' end), p_event, p_section, p_class, p_class_name, p_term, p_signoff, p_detail);
end;
$$;

revoke all on function public.log_result_signing(text, text, uuid, text, uuid, uuid, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Settings per section
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_section_settings (
  section text primary key check (section in ('nursery_primary', 'junior_secondary', 'senior_secondary')),
  -- Class positions (overall and per subject) on report cards.
  show_positions boolean not null default false,
  -- Certificates for the top places in class, and how many places (1 = best only, 2 = best and second, 3).
  award_top_places boolean not null default true,
  top_places smallint not null default 2 check (top_places between 1 and 3),
  award_best_in_subject boolean not null default true,
  award_welfare boolean not null default true,
  -- Printed under the head's signature, e.g. Head Teacher, Principal, Headmistress.
  signatory_title text not null check (length(btrim(signatory_title)) between 2 and 40),
  -- Print saved signatures on report cards and certificates (off = blank lines to sign by hand).
  print_signatures boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

insert into public.result_section_settings (section, signatory_title)
values ('nursery_primary', 'Head Teacher'), ('junior_secondary', 'Principal'), ('senior_secondary', 'Principal')
on conflict (section) do nothing;

alter table public.result_section_settings enable row level security;

drop policy if exists result_section_settings_staff_select on public.result_section_settings;
create policy result_section_settings_staff_select
  on public.result_section_settings
  for select
  to authenticated
  using ((select coalesce(public.is_staff(), false)));

revoke insert, update, delete, truncate on public.result_section_settings from anon, authenticated;
revoke all on public.result_section_settings from anon;

create or replace function public.set_result_section_settings(
  p_section text,
  p_show_positions boolean,
  p_award_top_places boolean,
  p_top_places integer,
  p_award_best_in_subject boolean,
  p_award_welfare boolean,
  p_signatory_title text,
  p_print_signatures boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  before_row public.result_section_settings%rowtype;
  after_row public.result_section_settings%rowtype;
  v_title text := regexp_replace(btrim(coalesce(p_signatory_title, '')), '\s+', ' ', 'g');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change the results and certificates settings.' using errcode = '42501';
  end if;
  if p_section is null or p_section not in ('nursery_primary', 'junior_secondary', 'senior_secondary') then
    raise exception 'Choose a section.';
  end if;
  if p_top_places is null or p_top_places not between 1 and 3 then
    raise exception 'Choose 1, 2 or 3 top places.';
  end if;
  if length(v_title) not between 2 and 40 then
    raise exception 'Type the title printed under the signature (2 to 40 letters), e.g. Head Teacher or Principal.';
  end if;

  select * into before_row from public.result_section_settings where section = p_section for update;

  insert into public.result_section_settings as s (
    section, show_positions, award_top_places, top_places, award_best_in_subject, award_welfare, signatory_title,
    print_signatures, updated_at, updated_by
  )
  values (
    p_section, coalesce(p_show_positions, false), coalesce(p_award_top_places, false), p_top_places,
    coalesce(p_award_best_in_subject, false), coalesce(p_award_welfare, false), v_title,
    coalesce(p_print_signatures, false), now(), auth.uid()
  )
  on conflict (section) do update set
    show_positions = excluded.show_positions,
    award_top_places = excluded.award_top_places,
    top_places = excluded.top_places,
    award_best_in_subject = excluded.award_best_in_subject,
    award_welfare = excluded.award_welfare,
    signatory_title = excluded.signatory_title,
    print_signatures = excluded.print_signatures,
    updated_at = excluded.updated_at,
    updated_by = excluded.updated_by
  returning * into after_row;

  if before_row.section is null
     or (to_jsonb(before_row) - 'updated_at' - 'updated_by') is distinct from (to_jsonb(after_row) - 'updated_at' - 'updated_by') then
    perform public.log_result_signing(
      'settings_changed', p_section,
      p_detail => jsonb_build_object(
        'before', to_jsonb(before_row) - 'updated_at' - 'updated_by' - 'section',
        'after', to_jsonb(after_row) - 'updated_at' - 'updated_by' - 'section'
      )
    );
  end if;
end;
$$;

revoke all on function public.set_result_section_settings(text, boolean, boolean, integer, boolean, boolean, text, boolean) from public, anon;
grant execute on function public.set_result_section_settings(text, boolean, boolean, integer, boolean, boolean, text, boolean) to authenticated;

-- An admin moves a secondary class between junior and senior secondary (the only choice a level leaves open).
create or replace function public.set_class_section(p_class uuid, p_section text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  c record;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change a class''s section.' using errcode = '42501';
  end if;
  select id, name, level, section into c from public.classes where id = p_class for update;
  if c.id is null then
    raise exception 'That class could not be found.';
  end if;
  if c.level <> 'secondary' or p_section not in ('junior_secondary', 'senior_secondary') then
    raise exception 'Only secondary classes can be moved, between junior and senior secondary.';
  end if;
  if c.section = p_section then
    return;
  end if;
  update public.classes set section = p_section, updated_at = now() where id = p_class;
  perform public.log_result_signing('section_changed', p_section, p_class, c.name,
    p_detail => jsonb_build_object('from', c.section, 'to', p_section));
end;
$$;

revoke all on function public.set_class_section(uuid, text) from public, anon;
grant execute on function public.set_class_section(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Who signs as Head Teacher / Principal, per class
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_signatories (
  class_id uuid primary key references public.classes(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  assigned_by uuid references auth.users(id) on delete set null,
  assigned_at timestamptz not null default now()
);

create index if not exists result_signatories_user_idx on public.result_signatories(user_id);

alter table public.result_signatories enable row level security;

drop policy if exists result_signatories_staff_select on public.result_signatories;
create policy result_signatories_staff_select
  on public.result_signatories
  for select
  to authenticated
  using ((select coalesce(public.is_staff(), false)));

revoke insert, update, delete, truncate on public.result_signatories from anon, authenticated;
revoke all on public.result_signatories from anon;

-- Classes the signed-in person signs as Head Teacher / Principal (for cheap access rules).
create or replace function public.rls_signatory_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(class_id), '{}'::uuid[]) from public.result_signatories where user_id = auth.uid();
$$;

revoke all on function public.rls_signatory_class_ids() from public, anon;
grant execute on function public.rls_signatory_class_ids() to authenticated;

-- Admins give (p_user) or take away (p_user null) the head's signing line for a list of classes.
-- Only admins and teachers can sign. Returns how many classes changed.
create or replace function public.set_class_signatories(p_class_ids uuid[], p_user uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  c record;
  old_user uuid;
  v_role text;
  changed integer := 0;
  names jsonb;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can choose who signs results.' using errcode = '42501';
  end if;
  if p_class_ids is null or cardinality(p_class_ids) = 0 then
    raise exception 'Tick at least one class.';
  end if;
  if p_user is not null then
    select role::text into v_role from public.profiles where id = p_user;
    if v_role is null or v_role not in ('super_admin', 'admin', 'teacher') then
      raise exception 'Only admins and teachers can sign results. Choose someone with a teacher or admin account.';
    end if;
  end if;

  for c in select id, name, section from public.classes where id = any(p_class_ids) order by name loop
    select user_id into old_user from public.result_signatories where class_id = c.id for update;
    if p_user is null then
      if old_user is null then continue; end if;
      delete from public.result_signatories where class_id = c.id;
    else
      if old_user = p_user then continue; end if;
      insert into public.result_signatories (class_id, user_id, assigned_by, assigned_at)
      values (c.id, p_user, auth.uid(), now())
      on conflict (class_id) do update set user_id = excluded.user_id, assigned_by = excluded.assigned_by, assigned_at = excluded.assigned_at;
    end if;
    select jsonb_build_object(
      'from', old_user, 'from_name', (select coalesce(full_name, email) from public.profiles where id = old_user),
      'to', p_user, 'to_name', (select coalesce(full_name, email) from public.profiles where id = p_user)
    ) into names;
    perform public.log_result_signing(case when p_user is null then 'signatory_removed' else 'signatory_set' end,
      c.section, c.id, c.name, p_detail => names);
    changed := changed + 1;
  end loop;
  return changed;
end;
$$;

revoke all on function public.set_class_signatories(uuid[], uuid) from public, anon;
grant execute on function public.set_class_signatories(uuid[], uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Signatures given to a class's results for a term
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_signoffs (
  id uuid primary key default gen_random_uuid(),
  -- Kept (as null) if the class is deleted; class_name still says which class it was.
  class_id uuid references public.classes(id) on delete set null,
  class_name text not null,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  line text not null check (line in ('class_teacher', 'head')),
  signed_by uuid references auth.users(id) on delete set null,
  -- Copies made when signing, on purpose: what was signed, as it was signed.
  signed_name text not null,
  signed_title text not null,
  signature text not null check (signature like 'data:image/png;base64,%' and length(signature) <= 400000),
  signed_at timestamptz not null default now(),
  -- Set when the signature stops counting: withdrawn, or the results changed after signing.
  ended_at timestamptz,
  ended_reason text,
  ended_by uuid references auth.users(id) on delete set null,
  constraint result_signoffs_ended check ((ended_at is null) = (ended_reason is null))
);

create unique index if not exists result_signoffs_one_current
  on public.result_signoffs(class_id, academic_term_id, line)
  where ended_at is null and class_id is not null;
create index if not exists result_signoffs_term_idx on public.result_signoffs(academic_term_id, class_id);

alter table public.result_signoffs enable row level security;

-- Read by the staff who print the class's results (admins, front desk through Published results, the class's
-- class teachers), the class's Head Teacher / Principal, and whoever signed. Parents and pupils see signatures only
-- printed on their own child's report card (the portal reads them on the server after its own checks).
drop policy if exists result_signoffs_select on public.result_signoffs;
create policy result_signoffs_select
  on public.result_signoffs
  for select
  to authenticated
  using (
    (select coalesce(public.is_admin(), false))
    or (select public.current_role()) = 'front_desk'
    or class_id = any ((select public.rls_teacher_class_ids())::uuid[])
    or class_id = any ((select public.rls_signatory_class_ids())::uuid[])
    or signed_by = (select auth.uid())
  );

revoke insert, update, delete, truncate on public.result_signoffs from anon, authenticated;
revoke all on public.result_signoffs from anon;

-- Final = the class's term results are published, or every subject on its report cards has its sheet submitted as
-- final. (The same subjects as the report card: the class's subjects plus any subject with a sheet this term.)
create or replace function public.results_are_final(p_class uuid, p_term uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  with subjects as (
    select subject_id from public.class_subjects where class_id = p_class
    union
    select subject_id from public.academic_assessments
    where class_id = p_class and academic_term_id = p_term and on_result_sheet = true
  )
  select coalesce(
    exists (
      select 1 from public.result_publications
      where scope = 'term_results' and class_id = p_class and academic_term_id = p_term
    )
    or (
      exists (select 1 from subjects)
      and not exists (
        select 1 from subjects s
        where not exists (
          select 1 from public.result_sheet_locks l
          where l.class_id = p_class and l.academic_term_id = p_term and l.subject_id = s.subject_id
        )
      )
    ),
    false
  );
$$;

revoke all on function public.results_are_final(uuid, uuid) from public, anon;
grant execute on function public.results_are_final(uuid, uuid) to authenticated;

-- Sign a list of classes for a term on one line ('class_teacher' or 'head'). Returns one row per class with what
-- happened: signed, already_signed, signed_by_other, not_yours, not_final, not_found. Signing one class never stops
-- the others: the page shows which ones need something first.
create or replace function public.sign_class_results(p_term uuid, p_class_ids uuid[], p_line text)
returns table (class_id uuid, class_name text, outcome text)
language plpgsql
security definer
set search_path = public
as $$
#variable_conflict use_column
declare
  who uuid := auth.uid();
  v_role text := public.current_role();
  sig record;
  c record;
  v_title text;
  v_existing record;
  v_id uuid;
begin
  if who is null or v_role is null or v_role not in ('super_admin', 'admin', 'teacher') then
    raise exception 'Only teachers and admins can sign results.' using errcode = '42501';
  end if;
  if p_line is null or p_line not in ('class_teacher', 'head') then
    raise exception 'Choose which line to sign.';
  end if;
  if not exists (select 1 from public.academic_terms where id = p_term) then
    raise exception 'That term could not be found.';
  end if;
  select signature, signed_name into sig from public.staff_signatures where user_id = who;
  if sig.signature is null then
    raise exception 'Save your signature on My profile first.';
  end if;

  for c in
    select x.id as wanted, cl.id, cl.name, cl.section
    from (select distinct unnest(coalesce(p_class_ids, '{}'::uuid[])) as id) x
    left join public.classes cl on cl.id = x.id
  loop
    if c.id is null then
      class_id := c.wanted; class_name := null; outcome := 'not_found'; return next; continue;
    end if;
    class_id := c.id; class_name := c.name;

    if p_line = 'class_teacher' and not coalesce(public.teacher_has_class(c.id), false) then
      outcome := 'not_yours'; return next; continue;
    end if;
    if p_line = 'head' and not exists (
      select 1 from public.result_signatories rs where rs.class_id = c.id and rs.user_id = who
    ) then
      outcome := 'not_yours'; return next; continue;
    end if;
    if not public.results_are_final(c.id, p_term) then
      outcome := 'not_final'; return next; continue;
    end if;

    select so.id, so.signed_by into v_existing
    from public.result_signoffs so
    where so.class_id = c.id and so.academic_term_id = p_term and so.line = p_line and so.ended_at is null;
    if v_existing.id is not null then
      outcome := case when v_existing.signed_by = who then 'already_signed' else 'signed_by_other' end;
      return next; continue;
    end if;

    if p_line = 'head' then
      select signatory_title into v_title from public.result_section_settings where section = c.section;
      v_title := coalesce(v_title, case c.section when 'nursery_primary' then 'Head Teacher' else 'Principal' end);
    else
      v_title := 'Class Teacher';
    end if;

    v_id := null;
    insert into public.result_signoffs (class_id, class_name, academic_term_id, line, signed_by, signed_name, signed_title, signature)
    values (c.id, c.name, p_term, p_line, who, sig.signed_name, v_title, sig.signature)
    on conflict (class_id, academic_term_id, line) where ended_at is null and class_id is not null do nothing
    returning id into v_id;

    if v_id is null then
      outcome := 'signed_by_other'; return next; continue;
    end if;
    perform public.log_result_signing('signed', c.section, c.id, c.name, p_term, v_id,
      jsonb_build_object('line', p_line, 'title', v_title, 'name', sig.signed_name));
    outcome := 'signed'; return next;
  end loop;
end;
$$;

revoke all on function public.sign_class_results(uuid, uuid[], text) from public, anon;
grant execute on function public.sign_class_results(uuid, uuid[], text) to authenticated;

-- Take a signature back (the person who signed it, or an admin), with a reason.
create or replace function public.withdraw_result_signoff(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  so record;
  v_reason text := regexp_replace(btrim(coalesce(p_reason, '')), '\s+', ' ', 'g');
begin
  select s.*, cl.section into so
  from public.result_signoffs s left join public.classes cl on cl.id = s.class_id
  where s.id = p_id for update of s;
  if so.id is null then
    raise exception 'That signature could not be found.';
  end if;
  if not (so.signed_by = auth.uid() or coalesce(public.is_admin(), false)) then
    raise exception 'Only the person who signed, or an admin, can take a signature back.' using errcode = '42501';
  end if;
  if so.ended_at is not null then
    return;
  end if;
  if length(v_reason) < 3 then
    raise exception 'Say why the signature is being taken back.';
  end if;
  update public.result_signoffs
  set ended_at = now(), ended_reason = 'Taken back: ' || v_reason, ended_by = auth.uid()
  where id = p_id;
  perform public.log_result_signing('withdrawn', so.section, so.class_id, so.class_name, so.academic_term_id, so.id,
    jsonb_build_object('line', so.line, 'reason', v_reason, 'signed_by_name', so.signed_name));
end;
$$;

revoke all on function public.withdraw_result_signoff(uuid, text) from public, anon;
grant execute on function public.withdraw_result_signoff(uuid, text) to authenticated;

-- When the results of a class and term change after they were signed, the signatures stop counting. Every change to
-- scores, columns, welfare ratings and every unlock is written to result_audit_log, so this one trigger sees them all.
create or replace function public.result_signoffs_lapse_on_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  so record;
begin
  if new.class_id is null or new.academic_term_id is null then
    return new;
  end if;
  if new.action not in (
    'score_added', 'score_changed', 'score_deleted', 'column_added', 'column_changed', 'column_removed',
    'rating_added', 'rating_changed', 'rating_deleted', 'sheet_unlocked', 'correction_approved'
  ) then
    return new;
  end if;
  for so in
    update public.result_signoffs s
    set ended_at = now(), ended_reason = 'Results changed after signing', ended_by = null
    where s.class_id = new.class_id and s.academic_term_id = new.academic_term_id and s.ended_at is null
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

drop trigger if exists result_signoffs_lapse_on_change on public.result_audit_log;
create trigger result_signoffs_lapse_on_change
  after insert on public.result_audit_log
  for each row execute function public.result_signoffs_lapse_on_change();

-- The Sign results page: the caller's classes for a term on each line they hold, with whether each is ready.
create or replace function public.my_result_signing(p_term uuid)
returns table (
  class_id uuid,
  class_name text,
  section text,
  line text,
  title text,
  is_final boolean,
  subjects_total integer,
  subjects_submitted integer,
  published boolean,
  signoff_id uuid,
  signed_by_me boolean,
  signed_name text,
  signed_at timestamptz,
  last_ended_reason text,
  last_ended_at timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  with mine as (
    select tca.class_id, 'class_teacher'::text as line
    from public.teacher_class_assignments tca
    where tca.teacher_id = auth.uid() and tca.active = true
      and public.current_role() in ('super_admin', 'admin', 'teacher')
    union
    select rs.class_id, 'head'::text
    from public.result_signatories rs
    where rs.user_id = auth.uid()
      and public.current_role() in ('super_admin', 'admin', 'teacher')
  ),
  subj as (
    select m.class_id, cs.subject_id from mine m join public.class_subjects cs on cs.class_id = m.class_id
    union
    select m.class_id, a.subject_id from mine m
    join public.academic_assessments a on a.class_id = m.class_id and a.academic_term_id = p_term and a.on_result_sheet = true
  )
  select
    cl.id, cl.name, cl.section, m.line,
    case when m.line = 'head'
      then coalesce(st.signatory_title, case cl.section when 'nursery_primary' then 'Head Teacher' else 'Principal' end)
      else 'Class Teacher' end,
    public.results_are_final(cl.id, p_term),
    (select count(*)::int from subj s where s.class_id = cl.id),
    (select count(*)::int from subj s
      where s.class_id = cl.id and exists (
        select 1 from public.result_sheet_locks l
        where l.class_id = cl.id and l.academic_term_id = p_term and l.subject_id = s.subject_id)),
    exists (select 1 from public.result_publications p
      where p.scope = 'term_results' and p.class_id = cl.id and p.academic_term_id = p_term),
    cur.id, cur.signed_by = auth.uid(), cur.signed_name, cur.signed_at,
    lastend.ended_reason, lastend.ended_at
  from mine m
  join public.classes cl on cl.id = m.class_id and cl.active = true
  left join public.result_section_settings st on st.section = cl.section
  left join public.result_signoffs cur
    on cur.class_id = cl.id and cur.academic_term_id = p_term and cur.line = m.line and cur.ended_at is null
  left join lateral (
    select e.ended_reason, e.ended_at from public.result_signoffs e
    where e.class_id = cl.id and e.academic_term_id = p_term and e.line = m.line and e.ended_at is not null
    order by e.ended_at desc limit 1
  ) lastend on true
  where p_term is not null
  order by cl.section, cl.name, m.line;
$$;

revoke all on function public.my_result_signing(uuid) from public, anon;
grant execute on function public.my_result_signing(uuid) to authenticated;

-- Admins: every active class for a term, with who should sign each line and who has.
create or replace function public.result_signing_overview(p_term uuid)
returns table (
  class_id uuid,
  class_name text,
  section text,
  is_final boolean,
  class_teacher_names text,
  class_teacher_signoff_id uuid,
  class_teacher_signed_name text,
  class_teacher_signed_at timestamptz,
  head_title text,
  head_name text,
  head_signoff_id uuid,
  head_signed_name text,
  head_signed_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
#variable_conflict use_column
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can see every class''s signatures.' using errcode = '42501';
  end if;
  return query
  select
    cl.id, cl.name, cl.section,
    public.results_are_final(cl.id, p_term),
    (select string_agg(coalesce(p.full_name, p.email), ', ' order by p.full_name)
      from public.teacher_class_assignments t join public.profiles p on p.id = t.teacher_id
      where t.class_id = cl.id and t.active = true),
    ct.id, ct.signed_name, ct.signed_at,
    coalesce(st.signatory_title, case cl.section when 'nursery_primary' then 'Head Teacher' else 'Principal' end),
    (select coalesce(p.full_name, p.email) from public.result_signatories rs join public.profiles p on p.id = rs.user_id where rs.class_id = cl.id),
    hd.id, hd.signed_name, hd.signed_at
  from public.classes cl
  left join public.result_section_settings st on st.section = cl.section
  left join public.result_signoffs ct
    on ct.class_id = cl.id and ct.academic_term_id = p_term and ct.line = 'class_teacher' and ct.ended_at is null
  left join public.result_signoffs hd
    on hd.class_id = cl.id and hd.academic_term_id = p_term and hd.line = 'head' and hd.ended_at is null
  where cl.active = true
  order by case cl.section when 'nursery_primary' then 0 when 'junior_secondary' then 1 else 2 end, cl.name;
end;
$$;

revoke all on function public.result_signing_overview(uuid) from public, anon;
grant execute on function public.result_signing_overview(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Saved signatures are private to their owner
-- ---------------------------------------------------------------------------------------------------------------

drop policy if exists staff_signatures_staff_select on public.staff_signatures;
drop policy if exists staff_signatures_own_select on public.staff_signatures;
create policy staff_signatures_own_select
  on public.staff_signatures
  for select
  to authenticated
  using (user_id = (select auth.uid()));

-- Admins see who has saved a signature (not the signature itself), to choose who signs.
create or replace function public.staff_signature_holders()
returns setof uuid
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can see who has saved a signature.' using errcode = '42501';
  end if;
  return query select user_id from public.staff_signatures;
end;
$$;

revoke all on function public.staff_signature_holders() from public, anon;
grant execute on function public.staff_signature_holders() to authenticated;

comment on column public.school_settings.head_teacher_id is
  'No longer used (10 Dec 2026): who signs as Head Teacher / Principal is now chosen per class in result_signatories.';

notify pgrst, 'reload schema';
