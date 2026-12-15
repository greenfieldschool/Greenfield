-- Subjects belong to a section, and a class only works with the subjects assigned to it (15 Dec 2026).
-- Safe to run twice. Changes no class's subject list by itself (the corrected lists are a separate, approved step).
--
-- Why: results were showing primary and college subjects together. Class subject lists had subjects from the other
-- section (e.g. YEAR4 had Biology, Chemistry and Further Mathematics), and a result sheet could be opened for any
-- subject, so report cards picked up sheets for subjects the class doesn't take.
--
-- 1. subjects.section: 'school' (creche and primary, Greenfield School), 'college' (secondary, Greenfield College)
--    or 'both'. Defaults to 'both' so nothing changes until each subject is set.
-- 2. class_subjects refuses a subject from the other section (a 'both' subject fits every class).
-- 3. ensure_result_sheet refuses to open a sheet for a subject that isn't assigned to the class.

alter table public.subjects add column if not exists section text not null default 'both';
alter table public.subjects drop constraint if exists subjects_section_check;
alter table public.subjects add constraint subjects_section_check check (section in ('school', 'college', 'both'));

create or replace function public.class_section(p_class uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case when c.level::text = 'secondary' then 'college' else 'school' end
  from public.classes c where c.id = p_class;
$$;

grant execute on function public.class_section(uuid) to authenticated;

create or replace function public.class_subjects_section_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  subj record;
  sect text := public.class_section(new.class_id);
begin
  select name, section into subj from public.subjects where id = new.subject_id;
  if subj.section is not null and subj.section <> 'both' and sect is not null and subj.section <> sect then
    raise exception '% is a % subject, so it can''t be given to a % class.',
      subj.name,
      case subj.section when 'college' then 'college' else 'creche and primary' end,
      case sect when 'college' then 'college' else 'creche or primary' end
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists class_subjects_section_guard on public.class_subjects;
create trigger class_subjects_section_guard
  before insert or update on public.class_subjects
  for each row execute function public.class_subjects_section_guard();

-- A subject can't move to a section that clashes with classes it is already assigned to.
create or replace function public.subjects_section_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  clash text;
begin
  if new.section is distinct from old.section and new.section <> 'both' then
    select string_agg(c.name, ', ' order by c.name) into clash
    from public.class_subjects cs join public.classes c on c.id = cs.class_id
    where cs.subject_id = new.id and public.class_section(c.id) <> new.section;
    if clash is not null then
      raise exception '% is still assigned to %. Take it off those classes first (Class subjects).', new.name, clash
        using errcode = 'check_violation';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists subjects_section_guard on public.subjects;
create trigger subjects_section_guard
  before update of section on public.subjects
  for each row execute function public.subjects_section_guard();

create or replace function public.ensure_result_sheet(p_class uuid, p_subject uuid, p_term uuid, p_columns jsonb)
returns integer
language plpgsql
set search_path = public
as $$
declare
  year_id uuid;
  col jsonb;
  pos int := 0;
begin
  if jsonb_typeof(p_columns) <> 'array' or jsonb_array_length(p_columns) = 0 then
    return 0;
  end if;
  -- Two people opening the same new sheet at once must not create the columns twice.
  perform pg_advisory_xact_lock(hashtext('result_sheet:' || p_class || ':' || p_subject || ':' || p_term));
  if exists (
    select 1 from public.academic_assessments
    where class_id = p_class and subject_id = p_subject and academic_term_id = p_term and on_result_sheet
  ) then
    return 0;
  end if;
  -- Only subjects the class takes (15 Dec 2026).
  if not exists (select 1 from public.class_subjects where class_id = p_class and subject_id = p_subject) then
    raise exception 'This subject isn''t assigned to this class. An admin can add it on Class subjects.'
      using errcode = 'check_violation';
  end if;
  if public.result_sheet_locked(p_class, p_subject, p_term) then
    return 0;
  end if;

  select academic_year_id into year_id from public.academic_terms where id = p_term;
  for col in select * from jsonb_array_elements(p_columns) loop
    pos := pos + 1;
    insert into public.academic_assessments (
      class_id, subject_id, academic_year_id, academic_term_id, on_result_sheet,
      title, assessment_type, component_group, max_score, position, created_by
    )
    values (
      p_class, p_subject, year_id, p_term, true,
      left(btrim(col->>'label'), 60),
      coalesce(nullif(col->>'group', ''), 'other'),
      case when col->>'group' in ('ca', 'exam', 'other') then col->>'group' else 'other' end,
      greatest(0.5, least(1000, (col->>'max')::numeric)),
      pos,
      auth.uid()
    );
  end loop;
  return pos;
end;
$$;
