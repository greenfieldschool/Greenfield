create extension if not exists pgcrypto;

do $$
begin
  create type public.app_role as enum (
    'super_admin',
    'admin',
    'teacher',
    'front_desk',
    'nurse',
    'parent',
    'student'
  );
exception
  when duplicate_object then null;
end
$$;

do $$
begin
  create type public.school_level as enum ('creche','primary','secondary');
exception
  when duplicate_object then null;
end
$$;

do $$
begin
  create type public.student_status as enum ('applied','enrolled','active','graduated','withdrawn','transferred');
exception
  when duplicate_object then null;
end
$$;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role public.app_role not null default 'parent',
  email text,
  full_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  profile_photo_url text
);

alter table public.profiles add column if not exists email text;

create unique index if not exists profiles_email_unique on public.profiles (lower(email));

alter table public.profiles enable row level security;

create or replace function public.current_role()
returns public.app_role
language sql
stable
security definer
set search_path = public
as $$
  select role from public.profiles where id = auth.uid();
$$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_role() in ('super_admin','admin','teacher','front_desk','nurse');
$$;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_role() in ('super_admin','admin');
$$;

create or replace function public.is_teacher()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_role() = 'teacher';
$$;

create policy "profiles_select_own"
  on public.profiles
  for select
  to authenticated
  using (id = auth.uid());

create policy "profiles_staff_select"
  on public.profiles
  for select
  to authenticated
  using (public.is_staff());

-- Lets people edit their own name and photo. The profiles_guard_role trigger (20261111_lock_role_changes.sql) stops
-- them changing their own role or email through it.
create policy "profiles_update_own_name"
  on public.profiles
  for update
  to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

create policy "profiles_admin_manage"
  on public.profiles
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, role, email, full_name)
  values (
    new.id,
    'parent',
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', new.email)
  )
  on conflict (id) do nothing;

  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists profiles_set_updated_at on public.profiles;
create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute procedure public.set_updated_at();

create table if not exists public.students (
  id uuid primary key default gen_random_uuid(),
  first_name text not null,
  middle_name text,
  last_name text not null,
  admission_number text,
  date_of_birth date,
  sex text,
  religion text,
  passport_photo_url text,
  profile_photo_url text,
  hobbies text[] not null default '{}'::text[],
  favorite_sports text,
  future_aspiration text,
  child_with text,
  admissions_application_id uuid,
  level public.school_level not null,
  class_id uuid,
  status public.student_status not null default 'applied',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.students
  add column if not exists class_id uuid;

alter table public.students
  add column if not exists admission_number text;

alter table public.students
  add column if not exists middle_name text;

alter table public.students
  add column if not exists sex text;

alter table public.students
  add column if not exists religion text;

alter table public.students
  add column if not exists passport_photo_url text;

alter table public.students
  add column if not exists profile_photo_url text;

alter table public.students
  add column if not exists hobbies text[] not null default '{}'::text[];

alter table public.students
  add column if not exists favorite_sports text;

alter table public.students
  add column if not exists future_aspiration text;

alter table public.students
  add column if not exists child_with text;

alter table public.students
  add column if not exists admissions_application_id uuid;

create unique index if not exists students_admission_number_key on public.students(admission_number);

create table if not exists public.classes (
  id uuid primary key default gen_random_uuid(),
  level public.school_level not null,
  name text not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (level, name)
);

create table if not exists public.teacher_class_assignments (
  teacher_id uuid not null references auth.users(id) on delete cascade,
  class_id uuid not null references public.classes(id) on delete cascade,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (teacher_id, class_id)
);

create index if not exists teacher_class_assignments_class_idx on public.teacher_class_assignments(class_id);

alter table public.teacher_class_assignments enable row level security;

create or replace function public.teacher_has_class(target_class_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists(
    select 1
    from public.teacher_class_assignments tca
    where tca.teacher_id = auth.uid()
      and tca.class_id = target_class_id
      and tca.active = true
  );
$$;

alter table public.students
  drop constraint if exists students_class_id_fkey;

alter table public.students
  add constraint students_class_id_fkey
  foreign key (class_id) references public.classes(id) on delete set null;

alter table public.students
  drop constraint if exists students_admissions_application_id_fkey;

alter table public.students
  add constraint students_admissions_application_id_fkey
  foreign key (admissions_application_id) references public.admissions_applications(id) on delete set null;

create table if not exists public.guardians (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  email text,
  phone text,
  profile_photo_url text,
  interests text[] not null default '{}'::text[],
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.student_guardians (
  student_id uuid not null references public.students(id) on delete cascade,
  guardian_id uuid not null references public.guardians(id) on delete cascade,
  relationship text,
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (student_id, guardian_id)
);

create table if not exists public.guardian_user_links (
  user_id uuid primary key references auth.users(id) on delete cascade,
  guardian_id uuid not null references public.guardians(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.student_user_links (
  user_id uuid primary key references auth.users(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Performance indexes for RLS policy lookups
create index if not exists student_user_links_student_id_idx on public.student_user_links(student_id);
create index if not exists guardian_user_links_guardian_id_idx on public.guardian_user_links(guardian_id);
create index if not exists profiles_id_role_idx on public.profiles(id, role);

create table if not exists public.activities (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.activity_enrollments (
  activity_id uuid not null references public.activities(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  primary key (activity_id, student_id)
);

create table if not exists public.attendance_records (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  date date not null,
  status text not null,
  created_at timestamptz not null default now(),
  unique (student_id, date)
);

create table if not exists public.incidents (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  occurred_at timestamptz not null default now(),
  category text not null,
  notes text,
  created_at timestamptz not null default now()
);

alter table public.students enable row level security;
alter table public.classes enable row level security;
alter table public.teacher_class_assignments enable row level security;
alter table public.guardians enable row level security;
alter table public.student_guardians enable row level security;
alter table public.guardian_user_links enable row level security;
alter table public.student_user_links enable row level security;
alter table public.activities enable row level security;
alter table public.activity_enrollments enable row level security;
alter table public.attendance_records enable row level security;
alter table public.incidents enable row level security;

drop policy if exists "students_staff_all" on public.students;
create policy "students_staff_all"
  on public.students
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

drop policy if exists "classes_staff_all" on public.classes;
create policy "classes_staff_all"
  on public.classes
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "students_parent_select"
  on public.students
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid()
        and sg.student_id = students.id
    )
  );

create policy "students_student_select"
  on public.students
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.student_user_links sul
      where sul.user_id = auth.uid()
        and sul.student_id = students.id
    )
  );

create policy "guardians_staff_all"
  on public.guardians
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "guardians_parent_select_own"
  on public.guardians
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.guardian_user_links gul
      where gul.user_id = auth.uid()
        and gul.guardian_id = guardians.id
    )
  );

create policy "student_guardians_staff_all"
  on public.student_guardians
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "student_guardians_parent_select"
  on public.student_guardians
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.guardian_user_links gul
      where gul.user_id = auth.uid()
        and gul.guardian_id = student_guardians.guardian_id
    )
  );

create policy "guardian_user_links_staff_all"
  on public.guardian_user_links
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "guardian_user_links_select_own"
  on public.guardian_user_links
  for select
  to authenticated
  using (user_id = auth.uid());

create policy "student_user_links_staff_all"
  on public.student_user_links
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "student_user_links_select_own"
  on public.student_user_links
  for select
  to authenticated
  using (user_id = auth.uid());

create policy "activities_staff_all"
  on public.activities
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "activities_portal_select"
  on public.activities
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.activity_enrollments ae
      join public.students s on s.id = ae.student_id
      where ae.activity_id = activities.id
        and (
          exists (
            select 1
            from public.student_user_links sul
            where sul.user_id = auth.uid()
              and sul.student_id = s.id
          )
          or exists (
            select 1
            from public.guardian_user_links gul
            join public.student_guardians sg on sg.guardian_id = gul.guardian_id
            where gul.user_id = auth.uid()
              and sg.student_id = s.id
          )
        )
    )
  );

create policy "activity_enrollments_staff_all"
  on public.activity_enrollments
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "activity_enrollments_portal_select"
  on public.activity_enrollments
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.student_user_links sul
      where sul.user_id = auth.uid()
        and sul.student_id = activity_enrollments.student_id
    )
    or exists (
      select 1
      from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid()
        and sg.student_id = activity_enrollments.student_id
    )
  );

create policy "attendance_staff_all"
  on public.attendance_records
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "attendance_portal_select"
  on public.attendance_records
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.student_user_links sul
      where sul.user_id = auth.uid()
        and sul.student_id = attendance_records.student_id
    )
    or exists (
      select 1
      from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid()
        and sg.student_id = attendance_records.student_id
    )
  );

create policy "incidents_staff_all"
  on public.incidents
  for all
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

create policy "incidents_portal_select"
  on public.incidents
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.student_user_links sul
      where sul.user_id = auth.uid()
        and sul.student_id = incidents.student_id
    )
    or exists (
      select 1
      from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid()
        and sg.student_id = incidents.student_id
    )
  );

drop trigger if exists students_set_updated_at on public.students;
create trigger students_set_updated_at
  before update on public.students
  for each row execute procedure public.set_updated_at();

drop trigger if exists guardians_set_updated_at on public.guardians;
create trigger guardians_set_updated_at
  before update on public.guardians
  for each row execute procedure public.set_updated_at();

drop trigger if exists activities_set_updated_at on public.activities;
create trigger activities_set_updated_at
  before update on public.activities
  for each row execute procedure public.set_updated_at();

create table if not exists public.inquiries (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  email text not null,
  message text not null,
  source text not null default 'web',
  created_at timestamptz not null default now()
);

alter table public.inquiries enable row level security;

drop policy if exists inquiries_insert_public on public.inquiries;
create policy inquiries_insert_public
  on public.inquiries
  for insert
  to public
  with check (true);

drop policy if exists inquiries_select_staff on public.inquiries;
create policy inquiries_select_staff
  on public.inquiries
  for select
  to authenticated
  using (public.is_staff());

create table if not exists public.admissions_applications (
  id uuid primary key default gen_random_uuid(),
  resume_token uuid not null unique default gen_random_uuid(),
  status text not null default 'lead',
  section public.school_level,
  parent_name text,
  phone text,
  email text,
  desired_start text,
  preferred_contact text,
  data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.admissions_applications enable row level security;

drop policy if exists admissions_applications_insert_public on public.admissions_applications;
create policy admissions_applications_insert_public
  on public.admissions_applications
  for insert
  to public
  with check (true);

drop policy if exists admissions_applications_select_staff on public.admissions_applications;
create policy admissions_applications_select_staff
  on public.admissions_applications
  for select
  to authenticated
  using (public.is_staff());

drop policy if exists admissions_applications_update_staff on public.admissions_applications;
create policy admissions_applications_update_staff
  on public.admissions_applications
  for update
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

drop trigger if exists admissions_applications_set_updated_at on public.admissions_applications;
create trigger admissions_applications_set_updated_at
  before update on public.admissions_applications
  for each row execute procedure public.set_updated_at();

create table if not exists public.career_jobs (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  title text not null,
  location text not null,
  employment_type text not null,
  summary text not null,
  responsibilities text[] not null default '{}'::text[],
  requirements text[] not null default '{}'::text[],
  reports_to text,
  compensation text,
  apply_email text,
  apply_whatsapp text,
  apply_link text,
  published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.career_jobs enable row level security;

drop policy if exists career_jobs_select_public_published on public.career_jobs;
create policy career_jobs_select_public_published
  on public.career_jobs
  for select
  to public
  using (published = true);

drop policy if exists career_jobs_select_staff on public.career_jobs;
create policy career_jobs_select_staff
  on public.career_jobs
  for select
  to authenticated
  using (public.is_staff());

drop policy if exists career_jobs_insert_staff on public.career_jobs;
create policy career_jobs_insert_staff
  on public.career_jobs
  for insert
  to authenticated
  with check (public.is_staff());

drop policy if exists career_jobs_update_staff on public.career_jobs;
create policy career_jobs_update_staff
  on public.career_jobs
  for update
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

drop policy if exists career_jobs_delete_staff on public.career_jobs;
create policy career_jobs_delete_staff
  on public.career_jobs
  for delete
  to authenticated
  using (public.is_staff());

drop trigger if exists career_jobs_set_updated_at on public.career_jobs;
create trigger career_jobs_set_updated_at
  before update on public.career_jobs
  for each row execute procedure public.set_updated_at();

create table if not exists public.career_applications (
  id uuid primary key default gen_random_uuid(),
  job_id uuid references public.career_jobs(id) on delete set null,
  job_slug text,
  job_title text,
  applicant_name text not null,
  applicant_email text not null,
  applicant_phone text,
  message text,
  cv_path text,
  cv_filename text,
  cv_content_type text,
  status text not null default 'new',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.career_applications enable row level security;

drop policy if exists career_applications_insert_public on public.career_applications;
create policy career_applications_insert_public
  on public.career_applications
  for insert
  to public
  with check (true);

drop policy if exists career_applications_select_staff on public.career_applications;
create policy career_applications_select_staff
  on public.career_applications
  for select
  to authenticated
  using (public.is_staff());

drop policy if exists career_applications_update_staff on public.career_applications;
create policy career_applications_update_staff
  on public.career_applications
  for update
  to authenticated
  using (public.is_staff())
  with check (public.is_staff());

drop trigger if exists career_applications_set_updated_at on public.career_applications;
create trigger career_applications_set_updated_at
  before update on public.career_applications
  for each row execute procedure public.set_updated_at();

 do $$
 begin
   create type public.finance_invoice_status as enum ('draft','issued','partially_paid','paid','void');
 exception
   when duplicate_object then null;
 end
 $$;

 do $$
 begin
   create type public.finance_adjustment_type as enum ('discount','waiver','penalty','writeoff');
 exception
   when duplicate_object then null;
 end
 $$;

 do $$
 begin
   create type public.finance_transaction_direction as enum ('inflow','outflow');
 exception
   when duplicate_object then null;
 end
 $$;

 do $$
 begin
   create type public.finance_transaction_status as enum ('posted','void');
 exception
   when duplicate_object then null;
 end
 $$;

 create table if not exists public.academic_years (
   id uuid primary key default gen_random_uuid(),
   name text not null,
   starts_on date,
   ends_on date,
   is_active boolean not null default false,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (name)
 );

 create table if not exists public.academic_terms (
   id uuid primary key default gen_random_uuid(),
   academic_year_id uuid not null references public.academic_years(id) on delete cascade,
   name text not null,
   starts_on date,
   ends_on date,
   is_active boolean not null default false,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (academic_year_id, name)
 );

 create table if not exists public.classes (
   id uuid primary key default gen_random_uuid(),
   level public.school_level not null,
   name text not null,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (level, name)
 );

 create table if not exists public.revenue_categories (
   id uuid primary key default gen_random_uuid(),
   name text not null,
   description text,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (name)
 );

 create table if not exists public.fee_components (
   id uuid primary key default gen_random_uuid(),
   name text not null,
   description text,
   revenue_category_id uuid references public.revenue_categories(id) on delete set null,
   expense_category_id uuid,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (name)
 );

 create table if not exists public.fee_schedules (
   id uuid primary key default gen_random_uuid(),
   name text not null,
   academic_year_id uuid not null references public.academic_years(id) on delete restrict,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   class_id uuid not null references public.classes(id) on delete restrict,
   currency text not null default 'NGN',
   notes text,
   active boolean not null default true,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (academic_year_id, academic_term_id, class_id)
 );

 create table if not exists public.fee_schedule_lines (
   id uuid primary key default gen_random_uuid(),
   fee_schedule_id uuid not null references public.fee_schedules(id) on delete cascade,
   fee_component_id uuid not null references public.fee_components(id) on delete restrict,
   amount numeric(12,2) not null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (fee_schedule_id, fee_component_id)
 );

 create index if not exists fee_schedules_year_term_class_idx on public.fee_schedules(academic_year_id, academic_term_id, class_id);
 create index if not exists fee_schedule_lines_fee_schedule_id_idx on public.fee_schedule_lines(fee_schedule_id);

 create table if not exists public.finance_invoices (
   id uuid primary key default gen_random_uuid(),
   invoice_no text,
   bill_to_guardian_id uuid not null references public.guardians(id) on delete restrict,
   student_id uuid references public.students(id) on delete set null,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   issue_date date not null default (now()::date),
   due_date date,
   status public.finance_invoice_status not null default 'draft',
   currency text not null default 'NGN',
   notes text,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (invoice_no)
 );

 alter table public.finance_invoices alter column invoice_no drop not null;

 create index if not exists finance_invoices_bill_to_guardian_id_idx on public.finance_invoices(bill_to_guardian_id);
 create index if not exists finance_invoices_student_id_idx on public.finance_invoices(student_id);
 create index if not exists finance_invoices_term_idx on public.finance_invoices(academic_year_id, academic_term_id);

 create table if not exists public.finance_invoice_items (
   id uuid primary key default gen_random_uuid(),
   invoice_id uuid not null references public.finance_invoices(id) on delete cascade,
   revenue_category_id uuid references public.revenue_categories(id) on delete set null,
   description text not null,
   quantity numeric(12,2) not null default 1,
   unit_amount numeric(12,2) not null default 0,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists finance_invoice_items_invoice_id_idx on public.finance_invoice_items(invoice_id);

 create table if not exists public.finance_invoice_adjustments (
   id uuid primary key default gen_random_uuid(),
   invoice_id uuid not null references public.finance_invoices(id) on delete cascade,
   type public.finance_adjustment_type not null,
   amount numeric(12,2) not null,
   notes text,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists finance_invoice_adjustments_invoice_id_idx on public.finance_invoice_adjustments(invoice_id);

 create table if not exists public.finance_payment_transactions (
   id uuid primary key default gen_random_uuid(),
   direction public.finance_transaction_direction not null default 'inflow',
   guardian_id uuid references public.guardians(id) on delete set null,
   student_id uuid references public.students(id) on delete set null,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   amount numeric(12,2) not null,
   currency text not null default 'NGN',
   provider text,
   provider_txn_id text,
   method text,
   reference text,
   notes text,
   paid_at timestamptz not null default now(),
   status public.finance_transaction_status not null default 'posted',
   received_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists finance_payment_transactions_guardian_id_idx on public.finance_payment_transactions(guardian_id);
 create index if not exists finance_payment_transactions_student_id_idx on public.finance_payment_transactions(student_id);
 create index if not exists finance_payment_transactions_term_idx on public.finance_payment_transactions(academic_year_id, academic_term_id);
 create index if not exists finance_payment_transactions_paid_at_idx on public.finance_payment_transactions(paid_at);
 create index if not exists finance_payment_transactions_provider_idx on public.finance_payment_transactions(provider, provider_txn_id);
 create unique index if not exists finance_payment_transactions_provider_unique on public.finance_payment_transactions(provider, provider_txn_id);

 create table if not exists public.finance_payment_allocations (
   id uuid primary key default gen_random_uuid(),
   payment_transaction_id uuid not null references public.finance_payment_transactions(id) on delete cascade,
   invoice_id uuid not null references public.finance_invoices(id) on delete cascade,
   amount numeric(12,2) not null,
   created_at timestamptz not null default now(),
   unique (payment_transaction_id, invoice_id)
 );

 create index if not exists finance_payment_allocations_invoice_id_idx on public.finance_payment_allocations(invoice_id);

 create table if not exists public.expense_categories (
   id uuid primary key default gen_random_uuid(),
   name text not null,
   description text,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (name)
 );

 alter table public.fee_components
   drop constraint if exists fee_components_expense_category_id_fkey;

 alter table public.fee_components
   add constraint fee_components_expense_category_id_fkey
   foreign key (expense_category_id) references public.expense_categories(id) on delete set null;

 create table if not exists public.finance_expenses (
   id uuid primary key default gen_random_uuid(),
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   category_id uuid references public.expense_categories(id) on delete set null,
   vendor_name text,
   description text,
   amount numeric(12,2) not null,
   currency text not null default 'NGN',
   method text,
   reference text,
   spent_at timestamptz not null default now(),
   attachment_path text,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists finance_expenses_term_idx on public.finance_expenses(academic_year_id, academic_term_id);
 create index if not exists finance_expenses_spent_at_idx on public.finance_expenses(spent_at);

 create table if not exists public.finance_budgets (
   id uuid primary key default gen_random_uuid(),
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   name text not null,
   notes text,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists finance_budgets_term_idx on public.finance_budgets(academic_year_id, academic_term_id);

 create table if not exists public.finance_budget_lines (
   id uuid primary key default gen_random_uuid(),
   budget_id uuid not null references public.finance_budgets(id) on delete cascade,
   expense_category_id uuid not null references public.expense_categories(id) on delete restrict,
   budgeted_amount numeric(12,2) not null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (budget_id, expense_category_id)
 );

 alter table public.academic_years enable row level security;
 alter table public.academic_terms enable row level security;
 alter table public.classes enable row level security;
 alter table public.students enable row level security;
 alter table public.revenue_categories enable row level security;
 alter table public.fee_components enable row level security;
 alter table public.fee_schedules enable row level security;
 alter table public.fee_schedule_lines enable row level security;
 alter table public.finance_invoices enable row level security;
 alter table public.finance_invoice_items enable row level security;
 alter table public.finance_invoice_adjustments enable row level security;
 alter table public.finance_payment_transactions enable row level security;
 alter table public.finance_payment_allocations enable row level security;
 alter table public.expense_categories enable row level security;
 alter table public.finance_expenses enable row level security;
 alter table public.finance_budgets enable row level security;
 alter table public.finance_budget_lines enable row level security;

 create table if not exists public.finance_invoice_counters (
   year int primary key,
   last_no int not null default 0,
   updated_at timestamptz not null default now()
 );

 create table if not exists public.finance_payment_intents (
   id uuid primary key default gen_random_uuid(),
   provider text not null,
   reference text not null,
   invoice_id uuid references public.finance_invoices(id) on delete set null,
   guardian_id uuid references public.guardians(id) on delete set null,
   student_id uuid references public.students(id) on delete set null,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   amount numeric(12,2) not null,
   currency text not null default 'NGN',
   provider_intent_id text,
   checkout_url text,
   status text not null default 'created',
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (provider, reference)
 );

 create index if not exists finance_payment_intents_invoice_id_idx on public.finance_payment_intents(invoice_id);

 create table if not exists public.finance_payment_events (
   id uuid primary key default gen_random_uuid(),
   provider text not null,
   event_type text,
   provider_event_id text,
   reference text,
   payload jsonb not null,
   headers jsonb not null default '{}'::jsonb,
   received_at timestamptz not null default now(),
   processed_at timestamptz,
   payment_transaction_id uuid references public.finance_payment_transactions(id) on delete set null,
   unique (provider, provider_event_id)
 );

 create index if not exists finance_payment_events_reference_idx on public.finance_payment_events(provider, reference);

 alter table public.finance_invoice_counters enable row level security;
 alter table public.finance_payment_intents enable row level security;
 alter table public.finance_payment_events enable row level security;

 drop policy if exists finance_invoice_counters_staff_all on public.finance_invoice_counters;
 create policy finance_invoice_counters_staff_all
   on public.finance_invoice_counters
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_payment_intents_staff_all on public.finance_payment_intents;
 create policy finance_payment_intents_staff_all
   on public.finance_payment_intents
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_payment_intents_parent_select_own on public.finance_payment_intents;
 create policy finance_payment_intents_parent_select_own
   on public.finance_payment_intents
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       where gul.user_id = auth.uid()
         and gul.guardian_id = finance_payment_intents.guardian_id
     )
   );

 drop policy if exists finance_payment_intents_parent_insert_own on public.finance_payment_intents;
 create policy finance_payment_intents_parent_insert_own
   on public.finance_payment_intents
   for insert
   to authenticated
   with check (
     provider = 'moniepoint'
     and exists (
       select 1
       from public.guardian_user_links gul
       where gul.user_id = auth.uid()
         and gul.guardian_id = finance_payment_intents.guardian_id
     )
   );

 drop policy if exists finance_payment_events_staff_select on public.finance_payment_events;
 create policy finance_payment_events_staff_select
   on public.finance_payment_events
   for select
   to authenticated
   using (public.is_staff());

 drop policy if exists finance_payment_events_staff_insert on public.finance_payment_events;
 create policy finance_payment_events_staff_insert
   on public.finance_payment_events
   for insert
   to authenticated
   with check (public.is_staff());

 drop policy if exists finance_payment_events_staff_update on public.finance_payment_events;
 create policy finance_payment_events_staff_update
   on public.finance_payment_events
   for update
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 create or replace function public.generate_invoice_no()
 returns text
 language plpgsql
 security definer
 set search_path = public
 as $$
 declare
   y int;
   next_no int;
 begin
   y := extract(year from now())::int;

   perform pg_advisory_xact_lock( ('x' || substr(md5('finance_invoice_' || y::text), 1, 16))::bit(64)::bigint );

   insert into public.finance_invoice_counters (year, last_no)
   values (y, 0)
   on conflict (year) do nothing;

   update public.finance_invoice_counters
     set last_no = last_no + 1,
         updated_at = now()
     where year = y
     returning last_no into next_no;

   return 'INV-' || y::text || '-' || lpad(next_no::text, 5, '0');
 end;
 $$;

 create or replace function public.finance_invoices_set_invoice_no()
 returns trigger
 language plpgsql
 security definer
 set search_path = public
 as $$
 begin
   if new.invoice_no is null or length(trim(new.invoice_no)) = 0 then
     new.invoice_no := public.generate_invoice_no();
   end if;
   return new;
 end;
 $$;

 drop trigger if exists finance_invoices_set_invoice_no on public.finance_invoices;
 create trigger finance_invoices_set_invoice_no
   before insert on public.finance_invoices
   for each row execute procedure public.finance_invoices_set_invoice_no();

 drop trigger if exists finance_invoice_counters_set_updated_at on public.finance_invoice_counters;
 create trigger finance_invoice_counters_set_updated_at
   before update on public.finance_invoice_counters
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_payment_intents_set_updated_at on public.finance_payment_intents;
 create trigger finance_payment_intents_set_updated_at
   before update on public.finance_payment_intents
   for each row execute procedure public.set_updated_at();

 drop policy if exists academic_years_staff_all on public.academic_years;
 create policy academic_years_staff_all
   on public.academic_years
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists academic_terms_staff_all on public.academic_terms;
 create policy academic_terms_staff_all
   on public.academic_terms
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists classes_staff_all on public.classes;
 create policy classes_staff_all
   on public.classes
   for all
   to authenticated
   using (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(id)
   )
   with check (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(id)
   );

 drop policy if exists students_staff_all on public.students;
 create policy students_staff_all
   on public.students
   for all
   to authenticated
   using (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   )
   with check (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   );

 drop policy if exists revenue_categories_staff_all on public.revenue_categories;
 create policy revenue_categories_staff_all
   on public.revenue_categories
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists fee_components_staff_all on public.fee_components;
 create policy fee_components_staff_all
   on public.fee_components
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists fee_schedules_staff_all on public.fee_schedules;
 create policy fee_schedules_staff_all
   on public.fee_schedules
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists fee_schedule_lines_staff_all on public.fee_schedule_lines;
 create policy fee_schedule_lines_staff_all
   on public.fee_schedule_lines
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists expense_categories_staff_all on public.expense_categories;
 create policy expense_categories_staff_all
   on public.expense_categories
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_invoices_staff_all on public.finance_invoices;
 create policy finance_invoices_staff_all
   on public.finance_invoices
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_invoices_parent_select_own on public.finance_invoices;
 create policy finance_invoices_parent_select_own
   on public.finance_invoices
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       where gul.user_id = auth.uid()
         and gul.guardian_id = finance_invoices.bill_to_guardian_id
     )
   );

 drop policy if exists finance_invoice_items_staff_all on public.finance_invoice_items;
 create policy finance_invoice_items_staff_all
   on public.finance_invoice_items
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_invoice_items_parent_select_own on public.finance_invoice_items;
 create policy finance_invoice_items_parent_select_own
   on public.finance_invoice_items
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.finance_invoices i
       join public.guardian_user_links gul on gul.guardian_id = i.bill_to_guardian_id
       where i.id = finance_invoice_items.invoice_id
         and gul.user_id = auth.uid()
     )
   );

 drop policy if exists finance_invoice_adjustments_staff_all on public.finance_invoice_adjustments;
 create policy finance_invoice_adjustments_staff_all
   on public.finance_invoice_adjustments
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_invoice_adjustments_parent_select_own on public.finance_invoice_adjustments;
 create policy finance_invoice_adjustments_parent_select_own
   on public.finance_invoice_adjustments
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.finance_invoices i
       join public.guardian_user_links gul on gul.guardian_id = i.bill_to_guardian_id
       where i.id = finance_invoice_adjustments.invoice_id
         and gul.user_id = auth.uid()
     )
   );

 drop policy if exists finance_payment_transactions_staff_all on public.finance_payment_transactions;
 create policy finance_payment_transactions_staff_all
   on public.finance_payment_transactions
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_payment_transactions_parent_select_own on public.finance_payment_transactions;
 create policy finance_payment_transactions_parent_select_own
   on public.finance_payment_transactions
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       where gul.user_id = auth.uid()
         and gul.guardian_id = finance_payment_transactions.guardian_id
     )
   );

 drop policy if exists finance_payment_allocations_staff_all on public.finance_payment_allocations;
 create policy finance_payment_allocations_staff_all
   on public.finance_payment_allocations
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_payment_allocations_parent_select_own on public.finance_payment_allocations;
 create policy finance_payment_allocations_parent_select_own
   on public.finance_payment_allocations
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.finance_invoices i
       join public.guardian_user_links gul on gul.guardian_id = i.bill_to_guardian_id
       where i.id = finance_payment_allocations.invoice_id
         and gul.user_id = auth.uid()
     )
   );

 drop policy if exists finance_expenses_staff_all on public.finance_expenses;
 create policy finance_expenses_staff_all
   on public.finance_expenses
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_budgets_staff_all on public.finance_budgets;
 create policy finance_budgets_staff_all
   on public.finance_budgets
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists finance_budget_lines_staff_all on public.finance_budget_lines;
 create policy finance_budget_lines_staff_all
   on public.finance_budget_lines
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop trigger if exists academic_years_set_updated_at on public.academic_years;
 create trigger academic_years_set_updated_at
   before update on public.academic_years
   for each row execute procedure public.set_updated_at();

 drop trigger if exists academic_terms_set_updated_at on public.academic_terms;
 create trigger academic_terms_set_updated_at
   before update on public.academic_terms
   for each row execute procedure public.set_updated_at();

 drop trigger if exists classes_set_updated_at on public.classes;
 create trigger classes_set_updated_at
   before update on public.classes
   for each row execute procedure public.set_updated_at();

 drop trigger if exists students_set_updated_at on public.students;
 create trigger students_set_updated_at
   before update on public.students
   for each row execute procedure public.set_updated_at();

 drop trigger if exists revenue_categories_set_updated_at on public.revenue_categories;
 create trigger revenue_categories_set_updated_at
   before update on public.revenue_categories
   for each row execute procedure public.set_updated_at();

 drop trigger if exists fee_components_set_updated_at on public.fee_components;
 create trigger fee_components_set_updated_at
   before update on public.fee_components
   for each row execute procedure public.set_updated_at();

 drop trigger if exists fee_schedules_set_updated_at on public.fee_schedules;
 create trigger fee_schedules_set_updated_at
   before update on public.fee_schedules
   for each row execute procedure public.set_updated_at();

 drop trigger if exists fee_schedule_lines_set_updated_at on public.fee_schedule_lines;
 create trigger fee_schedule_lines_set_updated_at
   before update on public.fee_schedule_lines
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_invoices_set_updated_at on public.finance_invoices;
 create trigger finance_invoices_set_updated_at
   before update on public.finance_invoices
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_invoice_items_set_updated_at on public.finance_invoice_items;
 create trigger finance_invoice_items_set_updated_at
   before update on public.finance_invoice_items
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_invoice_adjustments_set_updated_at on public.finance_invoice_adjustments;
 create trigger finance_invoice_adjustments_set_updated_at
   before update on public.finance_invoice_adjustments
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_payment_transactions_set_updated_at on public.finance_payment_transactions;
 create trigger finance_payment_transactions_set_updated_at
   before update on public.finance_payment_transactions
   for each row execute procedure public.set_updated_at();

 drop trigger if exists expense_categories_set_updated_at on public.expense_categories;
 create trigger expense_categories_set_updated_at
   before update on public.expense_categories
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_expenses_set_updated_at on public.finance_expenses;
 create trigger finance_expenses_set_updated_at
   before update on public.finance_expenses
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_budgets_set_updated_at on public.finance_budgets;
 create trigger finance_budgets_set_updated_at
   before update on public.finance_budgets
   for each row execute procedure public.set_updated_at();

 drop trigger if exists finance_budget_lines_set_updated_at on public.finance_budget_lines;
 create trigger finance_budget_lines_set_updated_at
   before update on public.finance_budget_lines
   for each row execute procedure public.set_updated_at();

 create or replace view public.finance_invoice_totals as
 select
   i.id as invoice_id,
   i.invoice_no,
   i.bill_to_guardian_id,
   i.student_id,
   i.academic_year_id,
   i.academic_term_id,
   i.issue_date,
   i.due_date,
   i.status,
   i.currency,
   coalesce(
     (
       select sum(ii.quantity * ii.unit_amount)
       from public.finance_invoice_items ii
       where ii.invoice_id = i.id
     ),
     0
   ) as items_total,
   coalesce(
     (
       select sum(a.amount)
       from public.finance_invoice_adjustments a
       where a.invoice_id = i.id
         and a.type in ('discount','waiver','writeoff')
     ),
     0
   ) as adjustments_minus_total,
   coalesce(
     (
       select sum(a.amount)
       from public.finance_invoice_adjustments a
       where a.invoice_id = i.id
         and a.type = 'penalty'
     ),
     0
   ) as adjustments_plus_total
 from public.finance_invoices i;

 create or replace view public.finance_invoice_balances as
 select
   t.invoice_id,
   t.invoice_no,
   t.bill_to_guardian_id,
   t.student_id,
   t.academic_year_id,
   t.academic_term_id,
   t.issue_date,
   t.due_date,
   t.status,
   t.currency,
   (t.items_total - t.adjustments_minus_total + t.adjustments_plus_total) as invoice_total,
   coalesce(
     (
       select sum(pa.amount)
       from public.finance_payment_allocations pa
       join public.finance_payment_transactions pt on pt.id = pa.payment_transaction_id
       where pa.invoice_id = t.invoice_id
         and pt.status = 'posted'
     ),
     0
   ) as allocated_total,
   (t.items_total - t.adjustments_minus_total + t.adjustments_plus_total)
   - coalesce(
     (
       select sum(pa.amount)
       from public.finance_payment_allocations pa
       join public.finance_payment_transactions pt on pt.id = pa.payment_transaction_id
       where pa.invoice_id = t.invoice_id
         and pt.status = 'posted'
     ),
     0
   ) as balance
 from public.finance_invoice_totals t;

 create or replace view public.finance_guardian_balances as
 select
   g.id as guardian_id,
   g.full_name,
   g.email,
   g.phone,
   coalesce(sum(b.invoice_total), 0) as invoiced_total,
   coalesce(sum(b.allocated_total), 0) as paid_total,
   coalesce(sum(b.balance), 0) as outstanding_total
 from public.guardians g
 left join public.finance_invoice_balances b on b.bill_to_guardian_id = g.id
 where b.status is null or b.status <> 'void'
 group by g.id, g.full_name, g.email, g.phone;


 create table if not exists public.subjects (
   id uuid primary key default gen_random_uuid(),
   name text not null,
   level public.school_level,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (name, level)
 );

 create table if not exists public.grading_scales (
   id uuid primary key default gen_random_uuid(),
   level public.school_level not null,
   grade text not null,
   min_score numeric(5,2) not null,
   max_score numeric(5,2) not null,
   gpa_points numeric(4,2),
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (level, grade)
 );

 create table if not exists public.assessment_weights (
   id uuid primary key default gen_random_uuid(),
   level public.school_level not null,
   assessment_type text not null,
   weight numeric(5,2) not null,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (level, assessment_type)
 );

 create table if not exists public.academic_assessments (
   id uuid primary key default gen_random_uuid(),
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   class_id uuid references public.classes(id) on delete set null,
   subject_id uuid references public.subjects(id) on delete restrict,
   assessment_type text not null,
   title text,
   max_score numeric(6,2) not null default 100,
   held_on date,
   published boolean not null default false,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists academic_assessments_term_class_subject_idx on public.academic_assessments(academic_year_id, academic_term_id, class_id, subject_id);

 create table if not exists public.academic_assessment_scores (
   id uuid primary key default gen_random_uuid(),
   assessment_id uuid not null references public.academic_assessments(id) on delete cascade,
   student_id uuid not null references public.students(id) on delete cascade,
   score numeric(6,2) not null,
   remarks text,
   graded_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (assessment_id, student_id)
 );

 create index if not exists academic_assessment_scores_student_idx on public.academic_assessment_scores(student_id);

 create table if not exists public.student_attendance (
   id uuid primary key default gen_random_uuid(),
   student_id uuid not null references public.students(id) on delete cascade,
   class_id uuid references public.classes(id) on delete set null,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   date date not null,
   status text not null,
   recorded_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (student_id, date)
 );

 create index if not exists student_attendance_term_student_idx on public.student_attendance(academic_year_id, academic_term_id, student_id);

 create table if not exists public.welfare_incidents (
   id uuid primary key default gen_random_uuid(),
   student_id uuid not null references public.students(id) on delete cascade,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   incident_type text not null,
   description text not null,
   action_taken text,
   severity int not null default 1,
   resolved boolean not null default false,
   reported_by uuid references auth.users(id) on delete set null,
   occurred_at timestamptz not null default now(),
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists welfare_incidents_term_student_idx on public.welfare_incidents(academic_year_id, academic_term_id, student_id);

 create table if not exists public.welfare_discipline_records (
   id uuid primary key default gen_random_uuid(),
   student_id uuid not null references public.students(id) on delete cascade,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   category text,
   description text not null,
   severity int not null default 1,
   sanction text,
   reported_by uuid references auth.users(id) on delete set null,
   occurred_at timestamptz not null default now(),
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );

 create index if not exists welfare_discipline_term_student_idx on public.welfare_discipline_records(academic_year_id, academic_term_id, student_id);

 create table if not exists public.student_uniform_checks (
   id uuid primary key default gen_random_uuid(),
   student_id uuid not null references public.students(id) on delete cascade,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   date date not null,
   ok boolean not null default true,
   notes text,
   recorded_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (student_id, date)
 );

 create index if not exists student_uniform_checks_term_student_idx on public.student_uniform_checks(academic_year_id, academic_term_id, student_id);

 create table if not exists public.welfare_scoring_rules (
   id uuid primary key default gen_random_uuid(),
   level public.school_level not null,
   absent_penalty numeric(6,2) not null default 2,
   late_penalty numeric(6,2) not null default 1,
   discipline_severity_penalty numeric(6,2) not null default 1,
   incident_severity_penalty numeric(6,2) not null default 1,
   uniform_fail_penalty numeric(6,2) not null default 1,
   gold_min numeric(6,2) not null default 85,
   silver_min numeric(6,2) not null default 70,
   bronze_min numeric(6,2) not null default 50,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (level)
 );

 create table if not exists public.result_publications (
   id uuid primary key default gen_random_uuid(),
   scope text not null,
   academic_year_id uuid references public.academic_years(id) on delete cascade,
   academic_term_id uuid references public.academic_terms(id) on delete cascade,
   level public.school_level,
   class_id uuid references public.classes(id) on delete set null,
   published_at timestamptz not null default now(),
   published_by uuid references auth.users(id) on delete set null,
   notes text,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (scope, academic_year_id, academic_term_id, level, class_id)
 );

 alter table public.subjects enable row level security;
 alter table public.grading_scales enable row level security;
 alter table public.assessment_weights enable row level security;
 alter table public.academic_assessments enable row level security;
 alter table public.academic_assessment_scores enable row level security;
 alter table public.student_attendance enable row level security;
 alter table public.welfare_incidents enable row level security;
 alter table public.welfare_discipline_records enable row level security;
 alter table public.student_uniform_checks enable row level security;
 alter table public.welfare_scoring_rules enable row level security;
 alter table public.result_publications enable row level security;

 drop policy if exists subjects_staff_all on public.subjects;
 drop policy if exists subjects_admin_all on public.subjects;
 create policy subjects_admin_all
   on public.subjects
   for all
   to authenticated
   using (public.is_admin())
   with check (public.is_admin());

 drop policy if exists subjects_portal_select on public.subjects;
 create policy subjects_portal_select
   on public.subjects
   for select
   to authenticated
   using (true);

 drop policy if exists grading_scales_staff_all on public.grading_scales;
 create policy grading_scales_staff_all
   on public.grading_scales
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists grading_scales_portal_select on public.grading_scales;
 create policy grading_scales_portal_select
   on public.grading_scales
   for select
   to authenticated
   using (true);

 drop policy if exists assessment_weights_staff_all on public.assessment_weights;
 create policy assessment_weights_staff_all
   on public.assessment_weights
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists assessment_weights_portal_select on public.assessment_weights;
 create policy assessment_weights_portal_select
   on public.assessment_weights
   for select
   to authenticated
   using (true);

 drop policy if exists welfare_scoring_rules_staff_all on public.welfare_scoring_rules;
 create policy welfare_scoring_rules_staff_all
   on public.welfare_scoring_rules
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists welfare_scoring_rules_portal_select on public.welfare_scoring_rules;
 create policy welfare_scoring_rules_portal_select
   on public.welfare_scoring_rules
   for select
   to authenticated
   using (true);

 drop policy if exists academic_assessments_staff_all on public.academic_assessments;
 create policy academic_assessments_staff_all
   on public.academic_assessments
   for all
   to authenticated
   using (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   )
   with check (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   );

 drop policy if exists academic_assessments_parent_student_select on public.academic_assessments;
 create policy academic_assessments_parent_student_select
   on public.academic_assessments
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.academic_assessment_scores s
       join public.students st on st.id = s.student_id
       left join public.guardian_user_links gul on gul.user_id = auth.uid()
       left join public.student_guardians sg on sg.guardian_id = gul.guardian_id and sg.student_id = st.id
       left join public.student_user_links sul on sul.user_id = auth.uid() and sul.student_id = st.id
       where s.assessment_id = academic_assessments.id
         and (sg.student_id is not null or sul.student_id is not null)
     )
   );

 drop policy if exists academic_assessment_scores_staff_all on public.academic_assessment_scores;
 create policy academic_assessment_scores_staff_all
   on public.academic_assessment_scores
   for all
   to authenticated
   using (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or exists (
       select 1
       from public.academic_assessments a
       where a.id = academic_assessment_scores.assessment_id
         and public.teacher_has_class(a.class_id)
     )
   )
   with check (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or exists (
       select 1
       from public.academic_assessments a
       where a.id = academic_assessment_scores.assessment_id
         and public.teacher_has_class(a.class_id)
     )
   );

 drop policy if exists academic_assessment_scores_parent_select on public.academic_assessment_scores;
 create policy academic_assessment_scores_parent_select
   on public.academic_assessment_scores
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       join public.student_guardians sg on sg.guardian_id = gul.guardian_id
       where gul.user_id = auth.uid()
         and sg.student_id = academic_assessment_scores.student_id
     )
   );

 drop policy if exists academic_assessment_scores_student_select on public.academic_assessment_scores;
 create policy academic_assessment_scores_student_select
   on public.academic_assessment_scores
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.student_user_links sul
       where sul.user_id = auth.uid()
         and sul.student_id = academic_assessment_scores.student_id
     )
   );

 drop policy if exists student_attendance_staff_all on public.student_attendance;
 create policy student_attendance_staff_all
   on public.student_attendance
   for all
   to authenticated
   using (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   )
   with check (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   );

 drop policy if exists student_attendance_parent_select on public.student_attendance;
 create policy student_attendance_parent_select
   on public.student_attendance
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       join public.student_guardians sg on sg.guardian_id = gul.guardian_id
       where gul.user_id = auth.uid()
         and sg.student_id = student_attendance.student_id
     )
   );

 drop policy if exists student_attendance_student_select on public.student_attendance;
 create policy student_attendance_student_select
   on public.student_attendance
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.student_user_links sul
       where sul.user_id = auth.uid()
         and sul.student_id = student_attendance.student_id
     )
   );

 drop policy if exists welfare_incidents_staff_all on public.welfare_incidents;
 create policy welfare_incidents_staff_all
   on public.welfare_incidents
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists welfare_incidents_parent_select on public.welfare_incidents;
 create policy welfare_incidents_parent_select
   on public.welfare_incidents
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       join public.student_guardians sg on sg.guardian_id = gul.guardian_id
       where gul.user_id = auth.uid()
         and sg.student_id = welfare_incidents.student_id
     )
   );

 drop policy if exists welfare_incidents_student_select on public.welfare_incidents;
 create policy welfare_incidents_student_select
   on public.welfare_incidents
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.student_user_links sul
       where sul.user_id = auth.uid()
         and sul.student_id = welfare_incidents.student_id
     )
   );

 drop policy if exists welfare_discipline_staff_all on public.welfare_discipline_records;
 create policy welfare_discipline_staff_all
   on public.welfare_discipline_records
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists welfare_discipline_parent_select on public.welfare_discipline_records;
 create policy welfare_discipline_parent_select
   on public.welfare_discipline_records
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       join public.student_guardians sg on sg.guardian_id = gul.guardian_id
       where gul.user_id = auth.uid()
         and sg.student_id = welfare_discipline_records.student_id
     )
   );

 drop policy if exists welfare_discipline_student_select on public.welfare_discipline_records;
 create policy welfare_discipline_student_select
   on public.welfare_discipline_records
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.student_user_links sul
       where sul.user_id = auth.uid()
         and sul.student_id = welfare_discipline_records.student_id
     )
   );

 drop policy if exists student_uniform_checks_staff_all on public.student_uniform_checks;
 create policy student_uniform_checks_staff_all
   on public.student_uniform_checks
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());

 drop policy if exists student_uniform_checks_parent_select on public.student_uniform_checks;
 create policy student_uniform_checks_parent_select
   on public.student_uniform_checks
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.guardian_user_links gul
       join public.student_guardians sg on sg.guardian_id = gul.guardian_id
       where gul.user_id = auth.uid()
         and sg.student_id = student_uniform_checks.student_id
     )
   );

 drop policy if exists student_uniform_checks_student_select on public.student_uniform_checks;
 create policy student_uniform_checks_student_select
   on public.student_uniform_checks
   for select
   to authenticated
   using (
     exists (
       select 1
       from public.student_user_links sul
       where sul.user_id = auth.uid()
         and sul.student_id = student_uniform_checks.student_id
     )
   );

 drop policy if exists result_publications_staff_all on public.result_publications;
 create policy result_publications_staff_all
   on public.result_publications
   for all
   to authenticated
   using (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   )
   with check (
     public.is_admin()
     or public.current_role() <> 'teacher'
     or public.teacher_has_class(class_id)
   );

 drop policy if exists result_publications_portal_select on public.result_publications;
 create policy result_publications_portal_select
   on public.result_publications
   for select
   to authenticated
   using (true);

 drop trigger if exists subjects_set_updated_at on public.subjects;
 create trigger subjects_set_updated_at
   before update on public.subjects
   for each row execute procedure public.set_updated_at();

 drop trigger if exists grading_scales_set_updated_at on public.grading_scales;
 create trigger grading_scales_set_updated_at
   before update on public.grading_scales
   for each row execute procedure public.set_updated_at();

 drop trigger if exists assessment_weights_set_updated_at on public.assessment_weights;
 create trigger assessment_weights_set_updated_at
   before update on public.assessment_weights
   for each row execute procedure public.set_updated_at();

 drop trigger if exists academic_assessments_set_updated_at on public.academic_assessments;
 create trigger academic_assessments_set_updated_at
   before update on public.academic_assessments
   for each row execute procedure public.set_updated_at();

 drop trigger if exists academic_assessment_scores_set_updated_at on public.academic_assessment_scores;
 create trigger academic_assessment_scores_set_updated_at
   before update on public.academic_assessment_scores
   for each row execute procedure public.set_updated_at();

 drop trigger if exists student_attendance_set_updated_at on public.student_attendance;
 create trigger student_attendance_set_updated_at
   before update on public.student_attendance
   for each row execute procedure public.set_updated_at();

 drop trigger if exists welfare_incidents_set_updated_at on public.welfare_incidents;
 create trigger welfare_incidents_set_updated_at
   before update on public.welfare_incidents
   for each row execute procedure public.set_updated_at();

 drop trigger if exists welfare_discipline_records_set_updated_at on public.welfare_discipline_records;
 create trigger welfare_discipline_records_set_updated_at
   before update on public.welfare_discipline_records
   for each row execute procedure public.set_updated_at();

 drop trigger if exists student_uniform_checks_set_updated_at on public.student_uniform_checks;
 create trigger student_uniform_checks_set_updated_at
   before update on public.student_uniform_checks
   for each row execute procedure public.set_updated_at();

 drop trigger if exists welfare_scoring_rules_set_updated_at on public.welfare_scoring_rules;
 create trigger welfare_scoring_rules_set_updated_at
   before update on public.welfare_scoring_rules
   for each row execute procedure public.set_updated_at();

 drop trigger if exists result_publications_set_updated_at on public.result_publications;
 create trigger result_publications_set_updated_at
   before update on public.result_publications
   for each row execute procedure public.set_updated_at();

 create or replace view public.academic_student_subject_term_summary as
 with base as (
   select
     s.id as student_id,
     a.academic_year_id,
     a.academic_term_id,
     a.class_id,
     c.level as class_level,
     a.subject_id,
     sub.name as subject_name,
     coalesce(
       sum(
         case
           when w.weight is not null then (sc.score / nullif(a.max_score, 0)) * 100 * (w.weight / 100)
           when a.assessment_type in ('first_ca', 'second_ca', 'exam_objective', 'exam_theory') then sc.score
           else 0
         end
       ),
       0
     ) as weighted_score
   from public.academic_assessment_scores sc
   join public.academic_assessments a on a.id = sc.assessment_id
   join public.students s on s.id = sc.student_id
   left join public.classes c on c.id = s.class_id
   join public.subjects sub on sub.id = a.subject_id
   left join public.assessment_weights w
     on w.active = true
    and w.level = c.level
    and w.assessment_type = a.assessment_type
   group by s.id, a.academic_year_id, a.academic_term_id, a.class_id, c.level, a.subject_id, sub.name
 )
 select
   b.student_id,
   b.academic_year_id,
   b.academic_term_id,
   b.class_id,
   b.class_level,
   b.subject_id,
   b.subject_name,
   b.weighted_score,
   gs.grade
 from base b
 left join public.grading_scales gs
   on gs.active = true
  and gs.level = b.class_level
  and b.weighted_score between gs.min_score and gs.max_score;

 create or replace view public.academic_student_term_summary as
 select
   student_id,
   academic_year_id,
   academic_term_id,
   class_id,
   class_level,
   coalesce(avg(weighted_score), 0) as average_score
 from public.academic_student_subject_term_summary
 group by student_id, academic_year_id, academic_term_id, class_id, class_level;

 create or replace view public.welfare_student_term_summary as
 with st as (
   select
     s.id as student_id,
     s.class_id,
     c.level as class_level,
     t.academic_year_id,
     t.academic_term_id,
     coalesce(sum(case when t.status = 'present' then 1 else 0 end), 0) as present_days,
     coalesce(sum(case when t.status = 'absent' then 1 else 0 end), 0) as absent_days,
     coalesce(sum(case when t.status = 'late' then 1 else 0 end), 0) as late_days
   from public.students s
   left join public.classes c on c.id = s.class_id
   left join public.student_attendance t on t.student_id = s.id
   group by s.id, s.class_id, c.level, t.academic_year_id, t.academic_term_id
 ), dis as (
   select
     student_id,
     academic_year_id,
     academic_term_id,
     count(*) as discipline_count,
     coalesce(sum(severity), 0) as discipline_severity_total
   from public.welfare_discipline_records
   group by student_id, academic_year_id, academic_term_id
 ), inc as (
   select
     student_id,
     academic_year_id,
     academic_term_id,
     count(*) as incident_count,
     coalesce(sum(severity), 0) as incident_severity_total
   from public.welfare_incidents
   group by student_id, academic_year_id, academic_term_id
 ), uni as (
   select
     student_id,
     academic_year_id,
     academic_term_id,
     count(*) as uniform_checks,
     coalesce(sum(case when ok = false then 1 else 0 end), 0) as uniform_failures
   from public.student_uniform_checks
   group by student_id, academic_year_id, academic_term_id
 )
 select
   st.student_id,
   st.academic_year_id,
   st.academic_term_id,
   st.class_id,
   st.class_level,
   st.present_days,
   st.absent_days,
   st.late_days,
   coalesce(dis.discipline_count, 0) as discipline_count,
   coalesce(dis.discipline_severity_total, 0) as discipline_severity_total,
   coalesce(inc.incident_count, 0) as incident_count,
   coalesce(inc.incident_severity_total, 0) as incident_severity_total,
   coalesce(uni.uniform_checks, 0) as uniform_checks,
   coalesce(uni.uniform_failures, 0) as uniform_failures,
   greatest(
     0,
     least(
       100,
       100
       - (coalesce(st.absent_days, 0) * r.absent_penalty)
       - (coalesce(st.late_days, 0) * r.late_penalty)
       - (coalesce(dis.discipline_severity_total, 0) * r.discipline_severity_penalty)
       - (coalesce(inc.incident_severity_total, 0) * r.incident_severity_penalty)
       - (coalesce(uni.uniform_failures, 0) * r.uniform_fail_penalty)
     )
   ) as welfare_score,
   case
     when greatest(
       0,
       least(
         100,
         100
         - (coalesce(st.absent_days, 0) * r.absent_penalty)
         - (coalesce(st.late_days, 0) * r.late_penalty)
         - (coalesce(dis.discipline_severity_total, 0) * r.discipline_severity_penalty)
         - (coalesce(inc.incident_severity_total, 0) * r.incident_severity_penalty)
         - (coalesce(uni.uniform_failures, 0) * r.uniform_fail_penalty)
       )
     ) >= r.gold_min then 'gold'
     when greatest(
       0,
       least(
         100,
         100
         - (coalesce(st.absent_days, 0) * r.absent_penalty)
         - (coalesce(st.late_days, 0) * r.late_penalty)
         - (coalesce(dis.discipline_severity_total, 0) * r.discipline_severity_penalty)
         - (coalesce(inc.incident_severity_total, 0) * r.incident_severity_penalty)
         - (coalesce(uni.uniform_failures, 0) * r.uniform_fail_penalty)
       )
     ) >= r.silver_min then 'silver'
     when greatest(
       0,
       least(
         100,
         100
         - (coalesce(st.absent_days, 0) * r.absent_penalty)
         - (coalesce(st.late_days, 0) * r.late_penalty)
         - (coalesce(dis.discipline_severity_total, 0) * r.discipline_severity_penalty)
         - (coalesce(inc.incident_severity_total, 0) * r.incident_severity_penalty)
         - (coalesce(uni.uniform_failures, 0) * r.uniform_fail_penalty)
       )
     ) >= r.bronze_min then 'bronze'
     else 'none'
   end as welfare_badge
 from st
 left join dis on dis.student_id = st.student_id and dis.academic_year_id is not distinct from st.academic_year_id and dis.academic_term_id is not distinct from st.academic_term_id
 left join inc on inc.student_id = st.student_id and inc.academic_year_id is not distinct from st.academic_year_id and inc.academic_term_id is not distinct from st.academic_term_id
 left join uni on uni.student_id = st.student_id and uni.academic_year_id is not distinct from st.academic_year_id and uni.academic_term_id is not distinct from st.academic_term_id
 left join public.welfare_scoring_rules r on r.active = true and r.level = st.class_level;

 insert into public.welfare_scoring_rules (level)
 values ('creche'), ('primary'), ('secondary')
 on conflict (level) do nothing;

 insert into public.assessment_weights (level, assessment_type, weight)
 values
   ('creche', 'weekly_test', 20),
   ('creche', 'mid_term', 20),
   ('creche', 'exam', 60),
   ('primary', 'weekly_test', 20),
   ('primary', 'mid_term', 20),
   ('primary', 'exam', 60),
   ('secondary', 'weekly_test', 20),
   ('secondary', 'mid_term', 20),
   ('secondary', 'exam', 60)
 on conflict (level, assessment_type) do nothing;

 insert into public.grading_scales (level, grade, min_score, max_score)
 values
   ('primary', 'A', 70, 100),
   ('primary', 'B', 60, 69.99),
   ('primary', 'C', 50, 59.99),
   ('primary', 'D', 45, 49.99),
   ('primary', 'E', 40, 44.99),
   ('primary', 'F', 0, 39.99),
   ('secondary', 'A', 70, 100),
   ('secondary', 'B', 60, 69.99),
   ('secondary', 'C', 50, 59.99),
   ('secondary', 'D', 45, 49.99),
   ('secondary', 'E', 40, 44.99),
   ('secondary', 'F', 0, 39.99)

 on conflict (level, grade) do nothing;


 create table if not exists public.exam_tests (
   id uuid primary key default gen_random_uuid(),
   subject_id uuid references public.subjects(id) on delete set null,
   name text not null,
   description text,
   duration_minutes int not null default 60,
   active boolean not null default true,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );
 
 create index if not exists exam_tests_subject_idx on public.exam_tests(subject_id);
 
 create table if not exists public.exam_questions (
   id uuid primary key default gen_random_uuid(),
   test_id uuid not null references public.exam_tests(id) on delete cascade,
   question_type text not null,
   prompt text not null,
   options jsonb,
   correct_answer jsonb,
   marks numeric(8,2) not null default 1,
   explanation text,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );
 
 alter table public.exam_questions drop column if exists correct_answer;
 alter table public.exam_questions drop column if exists explanation;
 
 create table if not exists public.exam_question_solutions (
   question_id uuid primary key references public.exam_questions(id) on delete cascade,
   correct_answer jsonb,
   explanation text,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );
 
 create index if not exists exam_questions_test_idx on public.exam_questions(test_id);
 
 create table if not exists public.exam_test_sessions (
   id uuid primary key default gen_random_uuid(),
   test_id uuid not null references public.exam_tests(id) on delete cascade,
   class_id uuid references public.classes(id) on delete set null,
   academic_year_id uuid references public.academic_years(id) on delete set null,
   academic_term_id uuid references public.academic_terms(id) on delete set null,
   starts_at timestamptz,
   ends_at timestamptz,
   status text not null default 'draft',
   requires_secret_code boolean not null default false,
   secret_code text,
   results_released_at timestamptz,
   results_released_by uuid references auth.users(id) on delete set null,
   results_release_note text,
   active boolean not null default true,
   created_by uuid references auth.users(id) on delete set null,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );
 
 create index if not exists exam_test_sessions_test_idx on public.exam_test_sessions(test_id);
 create index if not exists exam_test_sessions_class_idx on public.exam_test_sessions(class_id);
 
 create table if not exists public.exam_conductors (
   id uuid primary key default gen_random_uuid(),
   full_name text not null,
   email text,
   phone text,
   active boolean not null default true,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now()
 );
 
 create table if not exists public.exam_conductor_user_links (
   conductor_id uuid not null references public.exam_conductors(id) on delete cascade,
   user_id uuid not null references auth.users(id) on delete cascade,
   created_at timestamptz not null default now(),
   primary key (conductor_id, user_id),
   unique (user_id)
 );
 
 create table if not exists public.exam_session_conductors (
   session_id uuid not null references public.exam_test_sessions(id) on delete cascade,
   conductor_id uuid not null references public.exam_conductors(id) on delete cascade,
   created_at timestamptz not null default now(),
   primary key (session_id, conductor_id)
 );
 
 create table if not exists public.exam_attempts (
   id uuid primary key default gen_random_uuid(),
   session_id uuid not null references public.exam_test_sessions(id) on delete cascade,
   student_id uuid not null references public.students(id) on delete cascade,
   status text not null default 'in_progress',
   started_at timestamptz not null default now(),
   submitted_at timestamptz,
   graded_at timestamptz,
   obtained_marks numeric(10,2) not null default 0,
   max_marks numeric(10,2) not null default 0,
   percent numeric(6,2) not null default 0,
   secret_code_verified boolean not null default false,
   locked_at timestamptz,
   locked_reason text,
   lock_count int not null default 0,
   unlocked_at timestamptz,
   unlocked_by uuid references auth.users(id) on delete set null,
   unlock_note text,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (session_id, student_id)
 );
 
 create index if not exists exam_attempts_session_idx on public.exam_attempts(session_id);
 create index if not exists exam_attempts_student_idx on public.exam_attempts(student_id);
 
 create table if not exists public.exam_attempt_answers (
   id uuid primary key default gen_random_uuid(),
   attempt_id uuid not null references public.exam_attempts(id) on delete cascade,
   question_id uuid not null references public.exam_questions(id) on delete cascade,
   answer jsonb,
   is_correct boolean,
   awarded_marks numeric(10,2) not null default 0,
   feedback text,
   marked_by uuid references auth.users(id) on delete set null,
   marked_at timestamptz,
   created_at timestamptz not null default now(),
   updated_at timestamptz not null default now(),
   unique (attempt_id, question_id)
 );
 
 create index if not exists exam_attempt_answers_attempt_idx on public.exam_attempt_answers(attempt_id);
 
 create table if not exists public.exam_malpractice_events (
   id uuid primary key default gen_random_uuid(),
   attempt_id uuid not null references public.exam_attempts(id) on delete cascade,
   event_type text not null,
   event_data jsonb,
   created_at timestamptz not null default now()
 );
 
 create index if not exists exam_malpractice_attempt_idx on public.exam_malpractice_events(attempt_id);

-- Performance indexes for exam RLS policy lookups
create index if not exists exam_conductor_user_links_user_id_idx on public.exam_conductor_user_links(user_id);
create index if not exists exam_session_conductors_conductor_id_idx on public.exam_session_conductors(conductor_id);
create index if not exists exam_test_sessions_active_status_idx on public.exam_test_sessions(active, status) where active = true;
create index if not exists exam_test_sessions_class_active_idx on public.exam_test_sessions(class_id, active) where active = true;
create index if not exists exam_attempts_session_student_idx on public.exam_attempts(session_id, student_id);

 alter table public.exam_tests enable row level security;
 alter table public.exam_questions enable row level security;
 alter table public.exam_question_solutions enable row level security;
 alter table public.exam_test_sessions enable row level security;
 alter table public.exam_conductors enable row level security;
 alter table public.exam_conductor_user_links enable row level security;
 alter table public.exam_session_conductors enable row level security;
 alter table public.exam_attempts enable row level security;
 alter table public.exam_attempt_answers enable row level security;
 alter table public.exam_malpractice_events enable row level security;
 
 create or replace function public.is_exam_conductor() returns boolean
 language sql stable
 as $$
   select exists(
     select 1
     from public.exam_conductor_user_links l
     where l.user_id = auth.uid()
   );
 $$;
 
 create or replace function public.can_student_view_session_results(session_uuid uuid) returns boolean
 language sql stable parallel safe
 as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and (s.class_id is null or s.class_id = st.class_id)
      and s.results_released_at is not null
  );
$$;
 
 create or replace function public.can_student_view_session(session_uuid uuid) returns boolean
 language sql stable parallel safe
 as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and (s.class_id is null or s.class_id = st.class_id)
      and (
        (s.status = 'active' and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now()))
        or s.results_released_at is not null
      )
  );
$$;
 
 create or replace function public.can_conduct_session(session_uuid uuid) returns boolean
 language sql stable parallel safe
 as $$
  select exists(
    select 1
    from public.exam_conductor_user_links l
    inner join public.exam_session_conductors sc on sc.conductor_id = l.conductor_id
    where l.user_id = auth.uid()
      and sc.session_id = session_uuid
  );
$$;
 
 create or replace function public.current_student_id() returns uuid
 language sql stable parallel safe
 as $$
  select sul.student_id
  from public.student_user_links sul
  where sul.user_id = auth.uid()
  limit 1;
$$;

 create or replace function public.portal_identity()
 returns table (
   role text,
   student_id uuid,
   guardian_id uuid
 )
 language sql
 stable
 security definer
 set search_path = public
 as $$
   select
     (select p.role from public.profiles p where p.id = auth.uid() limit 1) as role,
     (select sul.student_id from public.student_user_links sul where sul.user_id = auth.uid() limit 1) as student_id,
     (select gul.guardian_id from public.guardian_user_links gul where gul.user_id = auth.uid() limit 1) as guardian_id;
 $$;

 grant execute on function public.portal_identity() to authenticated;

 create or replace function public.auto_link_student_by_email()
 returns uuid
 language plpgsql
 security definer
 set search_path = public
 as $$
 declare
   v_user_id uuid;
   v_email text;
   v_role text;
   v_existing_student_id uuid;
   v_admission_number text;
   v_matched_student_id uuid;
   v_at_pos int;
 begin
   v_user_id := auth.uid();
   if v_user_id is null then
     return null;
   end if;

   select p.role into v_role
   from public.profiles p
   where p.id = v_user_id;

   if v_role is distinct from 'student' then
     return null;
   end if;

   select sul.student_id into v_existing_student_id
   from public.student_user_links sul
   where sul.user_id = v_user_id;

   if v_existing_student_id is not null then
     return v_existing_student_id;
   end if;

   select u.email into v_email
   from auth.users u
   where u.id = v_user_id;

   if v_email is null or v_email = '' then
     return null;
   end if;

   v_at_pos := position('@' in v_email);
   if v_at_pos < 2 then
     return null;
   end if;

   v_admission_number := lower(substring(v_email from 1 for v_at_pos - 1));

   select s.id into v_matched_student_id
   from public.students s
   where lower(s.admission_number) = v_admission_number
   limit 1;

   if v_matched_student_id is null then
     return null;
   end if;

   insert into public.student_user_links (user_id, student_id)
   values (v_user_id, v_matched_student_id)
   on conflict (user_id) do update set student_id = excluded.student_id;

   return v_matched_student_id;
 end;
 $$;

 grant execute on function public.auto_link_student_by_email() to authenticated;
 
 create or replace function public.can_student_access_session(session_uuid uuid) returns boolean
 language sql stable parallel safe
 as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and s.status = 'active'
      and (s.class_id is null or s.class_id = st.class_id)
      and (s.starts_at is null or s.starts_at <= now())
      and (s.ends_at is null or s.ends_at >= now())
  );
$$;
 
 create or replace function public.start_exam_attempt(session_uuid uuid, secret_code_input text default null)
 returns uuid
 language plpgsql
 security definer
 set search_path = public
 as $$
 declare
   v_student_id uuid;
   v_attempt_id uuid;
   v_requires boolean;
   v_secret text;
 begin
   v_student_id := public.current_student_id();
   if v_student_id is null then
     raise exception 'Not a student user';
   end if;
 
   if not public.can_student_access_session(session_uuid) then
     raise exception 'Session not accessible';
   end if;
 
   select s.requires_secret_code, s.secret_code
   into v_requires, v_secret
   from public.exam_test_sessions s
   where s.id = session_uuid;
 
   if coalesce(v_requires, false) = true then
     if secret_code_input is null or length(btrim(secret_code_input)) = 0 then
       raise exception 'Secret code required';
     end if;
 
     if btrim(secret_code_input) <> coalesce(v_secret, '') then
       raise exception 'Invalid secret code';
     end if;
   end if;
 
   select a.id into v_attempt_id
   from public.exam_attempts a
   where a.session_id = session_uuid
     and a.student_id = v_student_id;
 
   if v_attempt_id is null then
     insert into public.exam_attempts (session_id, student_id, secret_code_verified)
     values (session_uuid, v_student_id, coalesce(v_requires, false) = false or btrim(secret_code_input) = coalesce(v_secret, ''))
     returning id into v_attempt_id;
   else
     update public.exam_attempts
       set secret_code_verified = true
     where id = v_attempt_id
       and coalesce(v_requires, false) = true
       and btrim(secret_code_input) = coalesce(v_secret, '');
   end if;
 
   insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
   values (v_attempt_id, 'start', jsonb_build_object('secret_code_required', coalesce(v_requires, false)));
 
   return v_attempt_id;
 end;
 $$;
 
 create or replace function public.submit_exam_attempt(attempt_uuid uuid)
 returns void
 language plpgsql
 security definer
 set search_path = public
 as $$
 declare
   v_student_id uuid;
   v_session_id uuid;
   v_test_id uuid;
   v_requires boolean;
   v_verified boolean;
   v_has_manual boolean;
   v_max numeric(10,2);
   v_obt numeric(10,2);
 begin
   v_student_id := public.current_student_id();
   if v_student_id is null then
     raise exception 'Not a student user';
   end if;
 
   select a.session_id, s.test_id, a.secret_code_verified, s.requires_secret_code
   into v_session_id, v_test_id, v_verified, v_requires
   from public.exam_attempts a
   join public.exam_test_sessions s on s.id = a.session_id
   where a.id = attempt_uuid
     and a.student_id = v_student_id;
 
   if v_session_id is null then
     raise exception 'Attempt not found';
   end if;
 
   if not public.can_student_access_session(v_session_id) then
     raise exception 'Session not accessible';
   end if;
 
   if coalesce(v_requires, false) = true and coalesce(v_verified, false) = false then
     raise exception 'Secret code not verified';
   end if;
 
   update public.exam_attempts
     set submitted_at = now(), status = 'submitted'
   where id = attempt_uuid
     and submitted_at is null
     and locked_at is null;
 
   with qs as (
     select id, question_type, marks
     from public.exam_questions
     where test_id = v_test_id
       and active = true
   ), sol as (
     select question_id, correct_answer
     from public.exam_question_solutions
   ), ans as (
     select question_id, answer
     from public.exam_attempt_answers
     where attempt_id = attempt_uuid
   ), scored as (
     select
       qs.id as question_id,
       qs.question_type,
       qs.marks,
       sol.correct_answer,
       ans.answer,
       case
         when qs.question_type in ('mcq_single', 'true_false') then
           (coalesce(ans.answer->>'value','') = coalesce(sol.correct_answer->>'value',''))
         when qs.question_type = 'fill_blank' then
           lower(btrim(coalesce(ans.answer->>'value',''))) = lower(btrim(coalesce(sol.correct_answer->>'value','')))
         else null
       end as is_correct
     from qs
     left join sol on sol.question_id = qs.id
     left join ans on ans.question_id = qs.id
   )
   update public.exam_attempt_answers a
   set
     is_correct = s.is_correct,
     awarded_marks = case when s.is_correct = true then s.marks else 0 end,
     marked_at = case when s.is_correct is not null then now() else a.marked_at end
   from scored s
   where a.attempt_id = attempt_uuid
     and a.question_id = s.question_id
     and s.is_correct is not null;
 
   select
     coalesce(sum(q.marks), 0),
     coalesce(sum(case when a.is_correct = true then q.marks else 0 end), 0),
     bool_or(q.question_type in ('short_answer','essay','mcq_multi'))
   into v_max, v_obt, v_has_manual
   from public.exam_questions q
   left join public.exam_attempt_answers a
     on a.question_id = q.id and a.attempt_id = attempt_uuid
   where q.test_id = v_test_id
     and q.active = true;
 
   update public.exam_attempts
   set
     max_marks = v_max,
     obtained_marks = v_obt,
     percent = case when v_max > 0 then (v_obt / v_max) * 100 else 0 end,
     graded_at = case when v_has_manual = false then now() else graded_at end,
     status = case when v_has_manual = false then 'graded' else status end
   where id = attempt_uuid;
 
   insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
   values (attempt_uuid, 'submit', jsonb_build_object('auto_graded', (v_has_manual = false)));
 end;
 $$;
 
 create or replace function public.lock_exam_attempt(attempt_uuid uuid, reason text, event_data jsonb default '{}'::jsonb)
 returns void
 language plpgsql
 security definer
 set search_path = public
 as $$
 declare
   v_student_id uuid;
   v_session_id uuid;
 begin
   v_student_id := public.current_student_id();
   if v_student_id is null then
     raise exception 'Not a student user';
   end if;
 
   select a.session_id into v_session_id
   from public.exam_attempts a
   where a.id = attempt_uuid
     and a.student_id = v_student_id;
 
   if v_session_id is null then
     raise exception 'Attempt not found';
   end if;
 
   if not public.can_student_access_session(v_session_id) then
     raise exception 'Session not accessible';
   end if;
 
   update public.exam_attempts
   set
     locked_at = now(),
     locked_reason = reason,
     lock_count = lock_count + 1,
     status = 'locked'
   where id = attempt_uuid
     and locked_at is null;
 
   insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
   values (attempt_uuid, 'lock', jsonb_build_object('reason', reason) || coalesce(event_data, '{}'::jsonb));
 end;
 $$;
 
 drop policy if exists exam_tests_staff_all on public.exam_tests;
 create policy exam_tests_staff_all
   on public.exam_tests
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_tests_student_select on public.exam_tests;
 create policy exam_tests_student_select
   on public.exam_tests
   for select
   to authenticated
   using (true);
 
 drop policy if exists exam_questions_staff_all on public.exam_questions;
 create policy exam_questions_staff_all
   on public.exam_questions
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_questions_student_select on public.exam_questions;
 create policy exam_questions_student_select
   on public.exam_questions
   for select
   to authenticated
   using (
     exists(
       select 1
       from public.exam_test_sessions s
       where s.test_id = exam_questions.test_id
         and public.can_student_view_session(s.id)
     )
   );
 
 drop policy if exists exam_question_solutions_staff_all on public.exam_question_solutions;
 create policy exam_question_solutions_staff_all
   on public.exam_question_solutions
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_question_solutions_student_select on public.exam_question_solutions;
 create policy exam_question_solutions_student_select
   on public.exam_question_solutions
   for select
   to authenticated
   using (
     exists(
       select 1
       from public.exam_questions q
       join public.exam_test_sessions s on s.test_id = q.test_id
       where q.id = exam_question_solutions.question_id
         and public.can_student_view_session_results(s.id)
     )
   );
 
 drop policy if exists exam_sessions_staff_all on public.exam_test_sessions;
 create policy exam_sessions_staff_all
   on public.exam_test_sessions
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_conductors_staff_all on public.exam_conductors;
 create policy exam_conductors_staff_all
   on public.exam_conductors
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_conductor_user_links_staff_all on public.exam_conductor_user_links;
 create policy exam_conductor_user_links_staff_all
   on public.exam_conductor_user_links
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_session_conductors_staff_all on public.exam_session_conductors;
 create policy exam_session_conductors_staff_all
   on public.exam_session_conductors
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_sessions_conductor_select on public.exam_test_sessions;
 create policy exam_sessions_conductor_select
   on public.exam_test_sessions
   for select
   to authenticated
   using (public.can_conduct_session(exam_test_sessions.id));
 
 drop policy if exists exam_sessions_student_select on public.exam_test_sessions;
 create policy exam_sessions_student_select
   on public.exam_test_sessions
   for select
   to authenticated
   using (public.can_student_view_session(exam_test_sessions.id));
 
 drop policy if exists exam_attempts_staff_all on public.exam_attempts;
 create policy exam_attempts_staff_all
   on public.exam_attempts
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_attempts_conductor_select on public.exam_attempts;
 create policy exam_attempts_conductor_select
   on public.exam_attempts
   for select
   to authenticated
   using (public.can_conduct_session(exam_attempts.session_id));
 
 drop policy if exists exam_attempts_conductor_unlock on public.exam_attempts;
 create policy exam_attempts_conductor_unlock
   on public.exam_attempts
   for update
   to authenticated
   using (public.can_conduct_session(exam_attempts.session_id))
   with check (public.can_conduct_session(exam_attempts.session_id));
 
 drop policy if exists exam_attempts_student_own on public.exam_attempts;
 create policy exam_attempts_student_own
   on public.exam_attempts
   for select
   to authenticated
   using (
     exists(
       select 1
       from public.student_user_links sul
       where sul.user_id = auth.uid()
         and sul.student_id = exam_attempts.student_id
     )
   );
 
 drop policy if exists exam_attempts_student_insert on public.exam_attempts;
 
 
 drop policy if exists exam_attempts_student_update on public.exam_attempts;
 
 
 drop policy if exists exam_attempt_answers_staff_all on public.exam_attempt_answers;
 create policy exam_attempt_answers_staff_all
   on public.exam_attempt_answers
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_attempt_answers_student_own on public.exam_attempt_answers;
 create policy exam_attempt_answers_student_own
   on public.exam_attempt_answers
   for all
   to authenticated
   using (
     exists(
       select 1
       from public.exam_attempts a
       join public.student_user_links sul on sul.student_id = a.student_id
       where a.id = exam_attempt_answers.attempt_id
         and sul.user_id = auth.uid()
         and a.locked_at is null
         and a.submitted_at is null
     )
   )
   with check (
     exists(
       select 1
       from public.exam_attempts a
       join public.student_user_links sul on sul.student_id = a.student_id
       where a.id = exam_attempt_answers.attempt_id
         and sul.user_id = auth.uid()
         and a.locked_at is null
         and a.submitted_at is null
     )
   );
 
 drop policy if exists exam_attempt_answers_student_select on public.exam_attempt_answers;
 create policy exam_attempt_answers_student_select
   on public.exam_attempt_answers
   for select
   to authenticated
   using (
     exists(
       select 1
       from public.exam_attempts a
       join public.student_user_links sul on sul.student_id = a.student_id
       where a.id = exam_attempt_answers.attempt_id
         and sul.user_id = auth.uid()
     )
   );
 
 drop policy if exists exam_malpractice_staff_all on public.exam_malpractice_events;
 create policy exam_malpractice_staff_all
   on public.exam_malpractice_events
   for all
   to authenticated
   using (public.is_staff())
   with check (public.is_staff());
 
 drop policy if exists exam_malpractice_conductor_all on public.exam_malpractice_events;
 create policy exam_malpractice_conductor_all
   on public.exam_malpractice_events
   for all
   to authenticated
   using (
     exists(
       select 1
       from public.exam_attempts a
       where a.id = exam_malpractice_events.attempt_id
         and public.can_conduct_session(a.session_id)
     )
   )
   with check (
     exists(
       select 1
       from public.exam_attempts a
       where a.id = exam_malpractice_events.attempt_id
         and public.can_conduct_session(a.session_id)
     )
   );
 
 drop trigger if exists exam_tests_set_updated_at on public.exam_tests;
 create trigger exam_tests_set_updated_at
   before update on public.exam_tests
   for each row execute procedure public.set_updated_at();
 
 drop trigger if exists exam_questions_set_updated_at on public.exam_questions;
 create trigger exam_questions_set_updated_at
   before update on public.exam_questions
   for each row execute procedure public.set_updated_at();
 
 drop trigger if exists exam_question_solutions_set_updated_at on public.exam_question_solutions;
 create trigger exam_question_solutions_set_updated_at
   before update on public.exam_question_solutions
   for each row execute procedure public.set_updated_at();
 
 drop trigger if exists exam_test_sessions_set_updated_at on public.exam_test_sessions;
 create trigger exam_test_sessions_set_updated_at
   before update on public.exam_test_sessions
   for each row execute procedure public.set_updated_at();
 
 drop trigger if exists exam_conductors_set_updated_at on public.exam_conductors;
 create trigger exam_conductors_set_updated_at
   before update on public.exam_conductors
   for each row execute procedure public.set_updated_at();
 
 drop trigger if exists exam_attempts_set_updated_at on public.exam_attempts;
 create trigger exam_attempts_set_updated_at
   before update on public.exam_attempts
   for each row execute procedure public.set_updated_at();
 
 drop trigger if exists exam_attempt_answers_set_updated_at on public.exam_attempt_answers;
 create trigger exam_attempt_answers_set_updated_at
   before update on public.exam_attempt_answers
   for each row execute procedure public.set_updated_at();
 
 create or replace view public.exam_attempt_list_v as
 select
   a.id as attempt_id,
   a.session_id,
   a.student_id,
   st.admission_number,
   st.first_name,
   st.last_name,
   a.obtained_marks,
   a.max_marks,
   a.percent,
   a.status,
   a.locked_at,
   a.lock_count,
   a.started_at,
   a.submitted_at
 from public.exam_attempts a
 join public.students st on st.id = a.student_id;
 
 create or replace view public.exam_session_summary_v as
 select
   s.id as session_id,
   s.test_id,
   t.name as test_name,
   t.subject_id,
   sub.name as subject_name,
   s.class_id,
   c.level as class_level,
   c.name as class_name,
   s.starts_at,
   s.ends_at,
   s.status,
   count(a.id) filter (where a.submitted_at is not null) as completions,
   count(a.id) filter (where a.submitted_at is null) as pending,
   count(a.id) filter (where a.locked_at is not null) as locked,
   coalesce(avg(a.percent), 0) as average_percent,
   coalesce(max(a.percent), 0) as highest_percent,
   coalesce(min(a.percent), 0) as lowest_percent
 from public.exam_test_sessions s
 join public.exam_tests t on t.id = s.test_id
 left join public.subjects sub on sub.id = t.subject_id
 left join public.classes c on c.id = s.class_id
 left join public.exam_attempts a on a.session_id = s.id
 group by s.id, s.test_id, t.name, t.subject_id, sub.name, s.class_id, c.level, c.name, s.starts_at, s.ends_at, s.status;

-- Subject management (see docs/migrations/20261009_subject_management.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- Subjects offered by each class
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.class_subjects (
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (class_id, subject_id)
);

create index if not exists class_subjects_subject_idx on public.class_subjects(subject_id);

alter table public.class_subjects enable row level security;

drop policy if exists class_subjects_admin_all on public.class_subjects;
create policy class_subjects_admin_all
  on public.class_subjects
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists class_subjects_select on public.class_subjects;
create policy class_subjects_select
  on public.class_subjects
  for select
  to authenticated
  using (true);

-- ---------------------------------------------------------------------------------------------------------------
-- Usage counts shown next to each subject
-- ---------------------------------------------------------------------------------------------------------------

create or replace view public.subject_usage
with (security_invoker = true)
as
select
  s.id as subject_id,
  (select count(*) from public.academic_assessments a where a.subject_id = s.id) as assessment_count,
  (
    select count(*)
    from public.academic_assessment_scores sc
    join public.academic_assessments a on a.id = sc.assessment_id
    where a.subject_id = s.id
  ) as score_count,
  (select count(*) from public.exam_tests t where t.subject_id = s.id) as test_count,
  (select count(*) from public.class_subjects cs where cs.subject_id = s.id) as class_count
from public.subjects s;

-- ---------------------------------------------------------------------------------------------------------------
-- Merging
-- ---------------------------------------------------------------------------------------------------------------

-- Name used to detect duplicates: lower case, trimmed, inner whitespace collapsed.
create or replace function public.subject_name_key(p_name text)
returns text
language sql
immutable
as $$
  select lower(regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g'));
$$;

-- Does the work without a permission check. Not callable through the API; use merge_subjects instead.
create or replace function public.merge_subjects_unchecked(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  src_assessment record;
  match_id uuid;
  moved_assessments int := 0;
  combined_assessments int := 0;
  moved_tests int := 0;
begin
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different subjects to merge';
  end if;
  if not exists (select 1 from public.subjects where id = p_source) then
    raise exception 'The subject to remove no longer exists';
  end if;
  if not exists (select 1 from public.subjects where id = p_target) then
    raise exception 'The subject to keep no longer exists';
  end if;

  -- Results: if the kept subject already has the same column (class, term, type), copy the scores across
  -- (scores already on the kept subject win), otherwise just re-point the assessment.
  for src_assessment in
    select * from public.academic_assessments where subject_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.subject_id = p_target
      and a.class_id is not distinct from src_assessment.class_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.assessment_type = src_assessment.assessment_type
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set subject_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.exam_tests set subject_id = p_target where subject_id = p_source;
  get diagnostics moved_tests = row_count;

  insert into public.class_subjects (class_id, subject_id)
  select cs.class_id, p_target from public.class_subjects cs where cs.subject_id = p_source
  on conflict do nothing;

  -- Keep the subject active if either one was.
  update public.subjects t
  set active = t.active or s.active
  from public.subjects s
  where t.id = p_target and s.id = p_source;

  delete from public.subjects where id = p_source;

  return jsonb_build_object(
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments,
    'moved_tests', moved_tests
  );
end;
$$;

revoke all on function public.merge_subjects_unchecked(uuid, uuid) from public, anon, authenticated;

create or replace function public.merge_subjects(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can merge subjects';
  end if;
  return public.merge_subjects_unchecked(p_source, p_target);
end;
$$;

revoke all on function public.merge_subjects(uuid, uuid) from public, anon;
grant execute on function public.merge_subjects(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Clean up exact duplicates that already exist, then block new ones
-- ---------------------------------------------------------------------------------------------------------------

-- Keeps the active one with the most results (oldest first on a tie) and merges the rest into it.
do $$
declare
  dup record;
begin
  for dup in
    with ranked as (
      select
        s.id,
        first_value(s.id) over (
          partition by public.subject_name_key(s.name), s.level
          order by s.active desc,
            (select count(*) from public.academic_assessments a where a.subject_id = s.id) desc,
            s.created_at asc
        ) as keep_id
      from public.subjects s
    )
    select id, keep_id from ranked where id <> keep_id
  loop
    perform public.merge_subjects_unchecked(dup.id, dup.keep_id);
  end loop;
end;
$$;

create unique index if not exists subjects_name_key_level_uidx
  on public.subjects (public.subject_name_key(name), level) nulls not distinct;


-- ===== From migrations/20261015_portal_exam_sessions.sql =====
-- Student exam list: fast, single-call lookup
--
-- The portal Exams page used to read exam_test_sessions directly under the student RLS policy. On some
-- databases that policy still calls public.can_student_view_session(), which itself reads
-- exam_test_sessions (and so re-enters the policy for every row). The page then hit its timeout and
-- showed "Exams temporarily unavailable — timeout" with no sessions listed.
--
-- 1. portal_student_exam_sessions() returns the sessions the signed-in student can sit right now, with
--    the test name, duration and class, in one call. It runs as security definer and applies the same
--    rules as the RLS policy (active, status = 'active', inside the date window, class matches or blank).
-- 2. The student select policies on exam_test_sessions, exam_questions and exam_question_solutions are
--    re-created in their inlined, non-recursive form (same as 20260310_exam_session_performance.sql) in
--    case that migration was never applied. Re-running is harmless.

create or replace function public.portal_student_exam_sessions()
returns table (
  id uuid,
  test_id uuid,
  test_name text,
  duration_minutes int,
  class_id uuid,
  class_level text,
  class_name text,
  starts_at timestamptz,
  ends_at timestamptz,
  requires_secret_code boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select
    s.id,
    s.test_id,
    t.name as test_name,
    t.duration_minutes,
    s.class_id,
    c.level::text as class_level,
    c.name as class_name,
    s.starts_at,
    s.ends_at,
    s.requires_secret_code
  from public.student_user_links sul
  join public.students st on st.id = sul.student_id
  join public.exam_test_sessions s
    on s.active = true
   and s.status = 'active'
   and (s.class_id is null or s.class_id = st.class_id)
   and (s.starts_at is null or s.starts_at <= now())
   and (s.ends_at is null or s.ends_at >= now())
  join public.exam_tests t on t.id = s.test_id
  left join public.classes c on c.id = s.class_id
  where sul.user_id = auth.uid()
  order by s.starts_at desc nulls last, t.name
  limit 100;
$$;

revoke all on function public.portal_student_exam_sessions() from public;
grant execute on function public.portal_student_exam_sessions() to authenticated;

drop policy if exists exam_sessions_student_select on public.exam_test_sessions;
create policy exam_sessions_student_select
  on public.exam_test_sessions
  for select
  to authenticated
  using (
    exists(
      select 1
      from public.student_user_links sul
      inner join public.students st on st.id = sul.student_id
      where sul.user_id = auth.uid()
        and exam_test_sessions.active = true
        and (exam_test_sessions.class_id is null or exam_test_sessions.class_id = st.class_id)
        and (
          (exam_test_sessions.status = 'active'
            and (exam_test_sessions.starts_at is null or exam_test_sessions.starts_at <= now())
            and (exam_test_sessions.ends_at is null or exam_test_sessions.ends_at >= now()))
          or exam_test_sessions.results_released_at is not null
        )
    )
  );

drop policy if exists exam_questions_student_select on public.exam_questions;
create policy exam_questions_student_select
  on public.exam_questions
  for select
  to authenticated
  using (
    public.is_staff()
    or exists(
      select 1
      from public.exam_test_sessions s
      inner join public.student_user_links sul on sul.user_id = auth.uid()
      inner join public.students st on st.id = sul.student_id
      where s.test_id = exam_questions.test_id
        and s.active = true
        and (s.class_id is null or s.class_id = st.class_id)
        and (
          (s.status = 'active' and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now()))
          or s.results_released_at is not null
        )
    )
  );

-- For exam_question_solutions: Inline the check instead of function call
drop policy if exists exam_question_solutions_student_select on public.exam_question_solutions;
create policy exam_question_solutions_student_select
  on public.exam_question_solutions
  for select
  to authenticated
  using (
    public.is_staff()
    or exists(
      select 1
      from public.exam_questions q
      inner join public.exam_test_sessions s on s.test_id = q.test_id
      inner join public.student_user_links sul on sul.user_id = auth.uid()
      inner join public.students st on st.id = sul.student_id
      where q.id = exam_question_solutions.question_id
        and s.active = true
        and (s.class_id is null or s.class_id = st.class_id)
        and s.results_released_at is not null
    )
  );

create index if not exists student_user_links_user_id_idx on public.student_user_links(user_id);

-- ===== From migrations/20261016_exam_question_images.sql =====
-- Pictures on exam questions
--
-- Teachers can attach one image (diagram, map, chart, photo) to a question. The image is uploaded
-- from the browser straight to the public "exam-images" storage bucket and the question keeps its URL.
--
-- 1. exam_questions.image_url holds the public URL of the picture (null when there is none).
-- 2. The "exam-images" bucket is public (students read pictures by URL), accepts PNG / JPG / WEBP / GIF
--    up to 2 MB, and only staff can upload, replace or delete files in it.
-- Re-running is harmless.

alter table public.exam_questions add column if not exists image_url text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('exam-images', 'exam-images', true, 2097152, array['image/png', 'image/jpeg', 'image/webp', 'image/gif'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists exam_images_public_read on storage.objects;
create policy exam_images_public_read
  on storage.objects
  for select
  using (bucket_id = 'exam-images');

drop policy if exists exam_images_staff_insert on storage.objects;
create policy exam_images_staff_insert
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'exam-images' and public.is_staff());

drop policy if exists exam_images_staff_update on storage.objects;
create policy exam_images_staff_update
  on storage.objects
  for update
  to authenticated
  using (bucket_id = 'exam-images' and public.is_staff())
  with check (bucket_id = 'exam-images' and public.is_staff());

drop policy if exists exam_images_staff_delete on storage.objects;
create policy exam_images_staff_delete
  on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'exam-images' and public.is_staff());

-- ===== From migrations/20261016_class_delete_merge.sql =====
-- Deleting and merging classes
--
-- 1. class_usage(class) counts everything that points at a class, shown on /admin/classes/[id].
-- 2. delete_class(class) deletes a class only when nothing uses it: no students (any status), fee schedules,
--    results, attendance, result publications or exam sessions. Its subject list and teacher assignments
--    are setup only and go with it.
-- 3. merge_classes(source, target) moves everything from a duplicate class onto the class being kept, then
--    deletes the duplicate:
--    - students move (and take the kept class's level), as do attendance and exam sessions
--    - results: a column (subject, term, type) that the kept class already has gets the duplicate's scores
--      copied in (scores already on the kept class win); otherwise the column is moved
--    - subjects offered and teacher assignments are added to the kept class
--    - result publications move unless the kept class already has the same one
--    - fee schedules move; if both classes have a schedule for the same year and term the merge stops, because
--      two fee schedules cannot be combined automatically. Fix that schedule first.
-- Only admins can run 2 and 3. Run the whole file once in the Supabase SQL editor. Re-running is harmless.

create or replace function public.class_usage(p_class uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'students', (select count(*) from public.students where class_id = p_class),
    'fee_schedules', (select count(*) from public.fee_schedules where class_id = p_class),
    'assessments', (select count(*) from public.academic_assessments where class_id = p_class),
    'attendance', (select count(*) from public.student_attendance where class_id = p_class),
    'publications', (select count(*) from public.result_publications where class_id = p_class),
    'exam_sessions', (select count(*) from public.exam_test_sessions where class_id = p_class),
    'subjects', (select count(*) from public.class_subjects where class_id = p_class),
    'teachers', (select count(*) from public.teacher_class_assignments where class_id = p_class)
  )
  where coalesce(public.is_staff(), false);
$$;

revoke all on function public.class_usage(uuid) from public, anon;
grant execute on function public.class_usage(uuid) to authenticated;

create or replace function public.delete_class(p_class uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  usage jsonb;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can delete classes';
  end if;
  if not exists (select 1 from public.classes where id = p_class) then
    raise exception 'This class no longer exists';
  end if;

  usage := public.class_usage(p_class);
  if (usage->>'students')::int > 0
    or (usage->>'fee_schedules')::int > 0
    or (usage->>'assessments')::int > 0
    or (usage->>'attendance')::int > 0
    or (usage->>'publications')::int > 0
    or (usage->>'exam_sessions')::int > 0 then
    raise exception 'This class is in use (students, fees, results, attendance or exams). Merge it into another class or deactivate it instead.';
  end if;

  delete from public.classes where id = p_class;
end;
$$;

revoke all on function public.delete_class(uuid) from public, anon;
grant execute on function public.delete_class(uuid) to authenticated;

create or replace function public.merge_classes(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target_level public.school_level;
  src_assessment record;
  match_id uuid;
  moved_students int := 0;
  moved_assessments int := 0;
  combined_assessments int := 0;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can merge classes';
  end if;
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different classes to merge';
  end if;
  if not exists (select 1 from public.classes where id = p_source) then
    raise exception 'The class to remove no longer exists';
  end if;
  select level into target_level from public.classes where id = p_target;
  if target_level is null then
    raise exception 'The class to keep no longer exists';
  end if;

  if exists (
    select 1
    from public.fee_schedules s
    join public.fee_schedules t
      on t.class_id = p_target
     and t.academic_year_id = s.academic_year_id
     and t.academic_term_id is not distinct from s.academic_term_id
    where s.class_id = p_source
  ) then
    raise exception 'Both classes have a fee schedule for the same year and term. Delete or fix the duplicate fee schedule first, then merge.';
  end if;

  update public.students set class_id = p_target, level = target_level where class_id = p_source;
  get diagnostics moved_students = row_count;

  update public.fee_schedules set class_id = p_target where class_id = p_source;

  for src_assessment in
    select * from public.academic_assessments where class_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.class_id = p_target
      and a.subject_id is not distinct from src_assessment.subject_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.assessment_type = src_assessment.assessment_type
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set class_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.student_attendance set class_id = p_target where class_id = p_source;
  update public.exam_test_sessions set class_id = p_target where class_id = p_source;

  update public.result_publications p
  set class_id = p_target
  where p.class_id = p_source
    and not exists (
      select 1
      from public.result_publications t
      where t.class_id = p_target
        and t.scope = p.scope
        and t.academic_year_id is not distinct from p.academic_year_id
        and t.academic_term_id is not distinct from p.academic_term_id
        and t.level is not distinct from p.level
    );
  delete from public.result_publications where class_id = p_source;

  insert into public.class_subjects (class_id, subject_id)
  select p_target, cs.subject_id from public.class_subjects cs where cs.class_id = p_source
  on conflict do nothing;

  insert into public.teacher_class_assignments (teacher_id, class_id, active)
  select tca.teacher_id, p_target, tca.active from public.teacher_class_assignments tca where tca.class_id = p_source
  on conflict (teacher_id, class_id) do update
    set active = public.teacher_class_assignments.active or excluded.active;

  -- Keep the class active if either one was.
  update public.classes t
  set active = t.active or s.active
  from public.classes s
  where t.id = p_target and s.id = p_source;

  delete from public.classes where id = p_source;

  return jsonb_build_object(
    'moved_students', moved_students,
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments
  );
end;
$$;

revoke all on function public.merge_classes(uuid, uuid) from public, anon;
grant execute on function public.merge_classes(uuid, uuid) to authenticated;

-- ===== From migrations/20261019_teacher_subject_assignments.sql =====
-- Teachers assigned to several classes and to subjects
--
-- Until now a teacher was assigned to classes only, and a teacher could open every exam test. Now:
--
--   Class teacher    (teacher_class_assignments, one row per class, as before)
--                    Sees the class's students, takes its attendance and works on every subject the class
--                    offers (Academics > Class subjects; every subject if the class has none set up).
--   Subject teacher  (teacher_subject_assignments, one row per class + subject)
--                    Sees the students of that class and works on that subject only: result scores,
--                    assessments, and the CBT tests / questions for that subject. No attendance, no
--                    editing students, no publishing results.
--
-- A teacher can be both, e.g. class teacher of Year 1 and the French teacher in every class.
-- The pages are managed by admins at Academics > Teacher assignments.
-- Teachers with only class assignments keep working as before; they just get the class's subjects.
--
-- This file also:
--  - limits teachers to the CBT tests, questions, solutions and sessions of the subjects they teach
--    (tests they created themselves stay theirs); admins and other staff are unchanged,
--  - fills exam_tests.created_by automatically,
--  - teaches merge_subjects, class_usage and merge_classes about subject assignments.
-- Run the whole file once in the Supabase SQL editor. Re-running is harmless.
-- Needs 20261009_subject_management.sql and 20261016_class_delete_merge.sql to have been run first.

-- ---------------------------------------------------------------------------------------------------------------
-- Subject assignments
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.teacher_subject_assignments (
  teacher_id uuid not null references auth.users(id) on delete cascade,
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (teacher_id, class_id, subject_id)
);

create index if not exists teacher_subject_assignments_class_idx on public.teacher_subject_assignments(class_id);
create index if not exists teacher_subject_assignments_subject_idx on public.teacher_subject_assignments(subject_id);

alter table public.teacher_subject_assignments enable row level security;

drop policy if exists teacher_subject_assignments_admin_all on public.teacher_subject_assignments;
create policy teacher_subject_assignments_admin_all
  on public.teacher_subject_assignments
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists teacher_subject_assignments_teacher_select on public.teacher_subject_assignments;
create policy teacher_subject_assignments_teacher_select
  on public.teacher_subject_assignments
  for select
  to authenticated
  using (teacher_id = auth.uid());

-- ---------------------------------------------------------------------------------------------------------------
-- Who may work on what
-- ---------------------------------------------------------------------------------------------------------------

-- Does the signed-in teacher teach this subject in this class? (class teacher: any subject the class offers)
create or replace function public.teacher_teaches(p_class uuid, p_subject uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    exists (
      select 1
      from public.teacher_subject_assignments a
      where a.teacher_id = auth.uid() and a.active = true
        and a.class_id = p_class and a.subject_id = p_subject
    )
    or (
      public.teacher_has_class(p_class)
      and (
        p_subject is null
        or not exists (select 1 from public.class_subjects cs where cs.class_id = p_class)
        or exists (select 1 from public.class_subjects cs where cs.class_id = p_class and cs.subject_id = p_subject)
      )
    );
$$;

-- Class teacher of this class, or teaches any subject in it (enough to see the class and its students).
create or replace function public.teacher_has_class_or_subject(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    public.teacher_has_class(p_class)
    or exists (
      select 1
      from public.teacher_subject_assignments a
      where a.teacher_id = auth.uid() and a.active = true and a.class_id = p_class
    );
$$;

-- Does the signed-in teacher teach this subject in any class? (decides who may set its CBT tests)
create or replace function public.teacher_teaches_subject(p_subject uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    p_subject is not null
    and (
      exists (
        select 1
        from public.teacher_subject_assignments a
        where a.teacher_id = auth.uid() and a.active = true and a.subject_id = p_subject
      )
      or exists (
        select 1
        from public.teacher_class_assignments tca
        where tca.teacher_id = auth.uid() and tca.active = true
          and (
            not exists (select 1 from public.class_subjects cs where cs.class_id = tca.class_id)
            or exists (select 1 from public.class_subjects cs where cs.class_id = tca.class_id and cs.subject_id = p_subject)
          )
      )
    );
$$;

-- May the signed-in staff member edit this test (and its questions, solutions and sessions)?
create or replace function public.can_manage_test(p_test uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() <> 'teacher')
    or (
      public.current_role() = 'teacher'
      and exists (
        select 1
        from public.exam_tests t
        where t.id = p_test
          and (t.created_by = auth.uid() or public.teacher_teaches_subject(t.subject_id))
      )
    );
$$;

revoke all on function public.teacher_teaches(uuid, uuid) from public, anon;
revoke all on function public.teacher_has_class_or_subject(uuid) from public, anon;
revoke all on function public.teacher_teaches_subject(uuid) from public, anon;
revoke all on function public.can_manage_test(uuid) from public, anon;
grant execute on function public.teacher_teaches(uuid, uuid) to authenticated;
grant execute on function public.teacher_has_class_or_subject(uuid) to authenticated;
grant execute on function public.teacher_teaches_subject(uuid) to authenticated;
grant execute on function public.can_manage_test(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Classes and students: subject teachers can read their classes (class teachers keep full access)
-- ---------------------------------------------------------------------------------------------------------------

drop policy if exists classes_subject_teacher_select on public.classes;
create policy classes_subject_teacher_select
  on public.classes
  for select
  to authenticated
  using (public.teacher_has_class_or_subject(id));

drop policy if exists students_subject_teacher_select on public.students;
create policy students_subject_teacher_select
  on public.students
  for select
  to authenticated
  using (public.teacher_has_class_or_subject(class_id));

-- ---------------------------------------------------------------------------------------------------------------
-- Results: teachers work only on the subjects they teach in each class
-- ---------------------------------------------------------------------------------------------------------------

drop policy if exists academic_assessments_staff_all on public.academic_assessments;
create policy academic_assessments_staff_all
  on public.academic_assessments
  for all
  to authenticated
  using (
    public.is_admin()
    or public.current_role() <> 'teacher'
    or public.teacher_teaches(class_id, subject_id)
  )
  with check (
    public.is_admin()
    or public.current_role() <> 'teacher'
    or public.teacher_teaches(class_id, subject_id)
  );

drop policy if exists academic_assessment_scores_staff_all on public.academic_assessment_scores;
create policy academic_assessment_scores_staff_all
  on public.academic_assessment_scores
  for all
  to authenticated
  using (
    public.is_admin()
    or public.current_role() <> 'teacher'
    or exists (
      select 1
      from public.academic_assessments a
      where a.id = academic_assessment_scores.assessment_id
        and public.teacher_teaches(a.class_id, a.subject_id)
    )
  )
  with check (
    public.is_admin()
    or public.current_role() <> 'teacher'
    or exists (
      select 1
      from public.academic_assessments a
      where a.id = academic_assessment_scores.assessment_id
        and public.teacher_teaches(a.class_id, a.subject_id)
    )
  );

-- ---------------------------------------------------------------------------------------------------------------
-- CBT: teachers set tests and questions only for the subjects they teach
-- ---------------------------------------------------------------------------------------------------------------

alter table public.exam_tests alter column created_by set default auth.uid();

drop policy if exists exam_tests_staff_all on public.exam_tests;
create policy exam_tests_staff_all
  on public.exam_tests
  for all
  to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.current_role() <> 'teacher')
    or (public.current_role() = 'teacher' and (created_by = auth.uid() or public.teacher_teaches_subject(subject_id)))
  )
  with check (
    public.is_admin()
    or (public.is_staff() and public.current_role() <> 'teacher')
    or (public.current_role() = 'teacher' and public.teacher_teaches_subject(subject_id))
  );

drop policy if exists exam_questions_staff_all on public.exam_questions;
create policy exam_questions_staff_all
  on public.exam_questions
  for all
  to authenticated
  using (public.can_manage_test(test_id))
  with check (public.can_manage_test(test_id));

drop policy if exists exam_question_solutions_staff_all on public.exam_question_solutions;
create policy exam_question_solutions_staff_all
  on public.exam_question_solutions
  for all
  to authenticated
  using (
    exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and public.can_manage_test(q.test_id))
  )
  with check (
    exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and public.can_manage_test(q.test_id))
  );

drop policy if exists exam_sessions_staff_all on public.exam_test_sessions;
create policy exam_sessions_staff_all
  on public.exam_test_sessions
  for all
  to authenticated
  using (public.can_manage_test(test_id))
  with check (public.can_manage_test(test_id));

-- ---------------------------------------------------------------------------------------------------------------
-- Merging and deleting keep subject assignments in step
-- ---------------------------------------------------------------------------------------------------------------

-- Same as before, plus: teachers assigned to the duplicate subject are assigned to the kept one.
create or replace function public.merge_subjects_unchecked(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  src_assessment record;
  match_id uuid;
  moved_assessments int := 0;
  combined_assessments int := 0;
  moved_tests int := 0;
begin
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different subjects to merge';
  end if;
  if not exists (select 1 from public.subjects where id = p_source) then
    raise exception 'The subject to remove no longer exists';
  end if;
  if not exists (select 1 from public.subjects where id = p_target) then
    raise exception 'The subject to keep no longer exists';
  end if;

  for src_assessment in
    select * from public.academic_assessments where subject_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.subject_id = p_target
      and a.class_id is not distinct from src_assessment.class_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.assessment_type = src_assessment.assessment_type
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set subject_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.exam_tests set subject_id = p_target where subject_id = p_source;
  get diagnostics moved_tests = row_count;

  insert into public.class_subjects (class_id, subject_id)
  select cs.class_id, p_target from public.class_subjects cs where cs.subject_id = p_source
  on conflict do nothing;

  insert into public.teacher_subject_assignments (teacher_id, class_id, subject_id, active)
  select tsa.teacher_id, tsa.class_id, p_target, tsa.active
  from public.teacher_subject_assignments tsa
  where tsa.subject_id = p_source
  on conflict (teacher_id, class_id, subject_id) do update
    set active = public.teacher_subject_assignments.active or excluded.active;

  update public.subjects t
  set active = t.active or s.active
  from public.subjects s
  where t.id = p_target and s.id = p_source;

  delete from public.subjects where id = p_source;

  return jsonb_build_object(
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments,
    'moved_tests', moved_tests
  );
end;
$$;

revoke all on function public.merge_subjects_unchecked(uuid, uuid) from public, anon, authenticated;

-- class_usage / delete_class / merge_classes (from 20261016_class_delete_merge.sql) with subject assignments.
create or replace function public.class_usage(p_class uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'students', (select count(*) from public.students where class_id = p_class),
    'fee_schedules', (select count(*) from public.fee_schedules where class_id = p_class),
    'assessments', (select count(*) from public.academic_assessments where class_id = p_class),
    'attendance', (select count(*) from public.student_attendance where class_id = p_class),
    'publications', (select count(*) from public.result_publications where class_id = p_class),
    'exam_sessions', (select count(*) from public.exam_test_sessions where class_id = p_class),
    'subjects', (select count(*) from public.class_subjects where class_id = p_class),
    'teachers', (select count(*) from public.teacher_class_assignments where class_id = p_class),
    'teacher_subjects', (select count(*) from public.teacher_subject_assignments where class_id = p_class)
  )
  where coalesce(public.is_staff(), false);
$$;

revoke all on function public.class_usage(uuid) from public, anon;
grant execute on function public.class_usage(uuid) to authenticated;

create or replace function public.merge_classes(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target_level public.school_level;
  src_assessment record;
  match_id uuid;
  moved_students int := 0;
  moved_assessments int := 0;
  combined_assessments int := 0;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can merge classes';
  end if;
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different classes to merge';
  end if;
  if not exists (select 1 from public.classes where id = p_source) then
    raise exception 'The class to remove no longer exists';
  end if;
  select level into target_level from public.classes where id = p_target;
  if target_level is null then
    raise exception 'The class to keep no longer exists';
  end if;

  if exists (
    select 1
    from public.fee_schedules s
    join public.fee_schedules t
      on t.class_id = p_target
     and t.academic_year_id = s.academic_year_id
     and t.academic_term_id is not distinct from s.academic_term_id
    where s.class_id = p_source
  ) then
    raise exception 'Both classes have a fee schedule for the same year and term. Delete or fix the duplicate fee schedule first, then merge.';
  end if;

  update public.students set class_id = p_target, level = target_level where class_id = p_source;
  get diagnostics moved_students = row_count;

  update public.fee_schedules set class_id = p_target where class_id = p_source;

  for src_assessment in
    select * from public.academic_assessments where class_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.class_id = p_target
      and a.subject_id is not distinct from src_assessment.subject_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.assessment_type = src_assessment.assessment_type
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set class_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.student_attendance set class_id = p_target where class_id = p_source;
  update public.exam_test_sessions set class_id = p_target where class_id = p_source;

  update public.result_publications p
  set class_id = p_target
  where p.class_id = p_source
    and not exists (
      select 1
      from public.result_publications t
      where t.class_id = p_target
        and t.scope = p.scope
        and t.academic_year_id is not distinct from p.academic_year_id
        and t.academic_term_id is not distinct from p.academic_term_id
        and t.level is not distinct from p.level
    );
  delete from public.result_publications where class_id = p_source;

  insert into public.class_subjects (class_id, subject_id)
  select p_target, cs.subject_id from public.class_subjects cs where cs.class_id = p_source
  on conflict do nothing;

  insert into public.teacher_class_assignments (teacher_id, class_id, active)
  select tca.teacher_id, p_target, tca.active from public.teacher_class_assignments tca where tca.class_id = p_source
  on conflict (teacher_id, class_id) do update
    set active = public.teacher_class_assignments.active or excluded.active;

  insert into public.teacher_subject_assignments (teacher_id, class_id, subject_id, active)
  select tsa.teacher_id, p_target, tsa.subject_id, tsa.active
  from public.teacher_subject_assignments tsa
  where tsa.class_id = p_source
  on conflict (teacher_id, class_id, subject_id) do update
    set active = public.teacher_subject_assignments.active or excluded.active;

  update public.classes t
  set active = t.active or s.active
  from public.classes s
  where t.id = p_target and s.id = p_source;

  delete from public.classes where id = p_source;

  return jsonb_build_object(
    'moved_students', moved_students,
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments
  );
end;
$$;

revoke all on function public.merge_classes(uuid, uuid) from public, anon;
grant execute on function public.merge_classes(uuid, uuid) to authenticated;

-- Term reports (see docs/migrations/20261022_term_reports.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Result sheet columns
-- ---------------------------------------------------------------------------------------------------------------

alter table public.academic_assessments add column if not exists on_result_sheet boolean not null default false;
alter table public.academic_assessments add column if not exists position int not null default 0;
alter table public.academic_assessments add column if not exists component_group text;

alter table public.academic_assessments drop constraint if exists academic_assessments_component_group_check;
alter table public.academic_assessments
  add constraint academic_assessments_component_group_check
  check (component_group is null or component_group in ('ca', 'exam', 'other'));

-- Existing sheets (the four fixed columns) become ordinary sheet columns.
update public.academic_assessments
set
  on_result_sheet = true,
  position = case assessment_type
    when 'first_ca' then 1
    when 'second_ca' then 2
    when 'exam_objective' then 3
    when 'exam_theory' then 4
  end,
  component_group = case when assessment_type in ('first_ca', 'second_ca') then 'ca' else 'exam' end
where assessment_type in ('first_ca', 'second_ca', 'exam_objective', 'exam_theory')
  and on_result_sheet = false;

create index if not exists academic_assessments_sheet_idx
  on public.academic_assessments(class_id, subject_id, academic_term_id)
  where on_result_sheet;

-- Default columns for new sheets. components: [{"label": "1st CA", "group": "ca", "max": 20}, ...]
create table if not exists public.result_layouts (
  id uuid primary key default gen_random_uuid(),
  level public.school_level,
  class_id uuid references public.classes(id) on delete cascade,
  subject_id uuid references public.subjects(id) on delete cascade,
  components jsonb not null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint result_layouts_scope_uniq unique nulls not distinct (level, class_id, subject_id),
  constraint result_layouts_components_is_array check (jsonb_typeof(components) = 'array')
);

alter table public.result_layouts enable row level security;

drop policy if exists result_layouts_staff_select on public.result_layouts;
create policy result_layouts_staff_select
  on public.result_layouts
  for select
  to authenticated
  using (public.is_staff());

drop policy if exists result_layouts_admin_all on public.result_layouts;
create policy result_layouts_admin_all
  on public.result_layouts
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Teachers may save the layout for a class + subject they teach.
drop policy if exists result_layouts_teacher_write on public.result_layouts;
create policy result_layouts_teacher_write
  on public.result_layouts
  for all
  to authenticated
  using (class_id is not null and subject_id is not null and public.teacher_teaches(class_id, subject_id))
  with check (class_id is not null and subject_id is not null and public.teacher_teaches(class_id, subject_id));

-- School-wide default: the previous fixed layout.
insert into public.result_layouts (level, class_id, subject_id, components)
values (
  null, null, null,
  '[{"label": "1st CA", "group": "ca", "max": 20},
    {"label": "2nd CA", "group": "ca", "max": 20},
    {"label": "Exam (Objective)", "group": "exam", "max": 30},
    {"label": "Exam (Theory)", "group": "exam", "max": 30}]'::jsonb
)
on conflict on constraint result_layouts_scope_uniq do nothing;

-- Subject score per student per term. Sheet columns: score / max x 100. Older weighted assessments (not on a
-- sheet) keep their weighted calculation, and are only used when the subject has no sheet that term.
create or replace view public.academic_student_subject_term_summary as
with sheet_max as (
  select a.academic_year_id, a.academic_term_id, a.class_id, a.subject_id, sum(a.max_score) as max_total
  from public.academic_assessments a
  where a.on_result_sheet
  group by a.academic_year_id, a.academic_term_id, a.class_id, a.subject_id
),
sheet as (
  select
    sc.student_id,
    a.academic_year_id,
    a.academic_term_id,
    a.class_id,
    a.subject_id,
    sum(sc.score) / nullif(m.max_total, 0) * 100 as weighted_score
  from public.academic_assessment_scores sc
  join public.academic_assessments a on a.id = sc.assessment_id and a.on_result_sheet
  join sheet_max m
    on m.class_id is not distinct from a.class_id
   and m.subject_id = a.subject_id
   and m.academic_year_id is not distinct from a.academic_year_id
   and m.academic_term_id is not distinct from a.academic_term_id
  group by sc.student_id, a.academic_year_id, a.academic_term_id, a.class_id, a.subject_id, m.max_total
),
legacy as (
  select
    sc.student_id,
    a.academic_year_id,
    a.academic_term_id,
    a.class_id,
    a.subject_id,
    coalesce(sum(case when w.weight is not null then (sc.score / nullif(a.max_score, 0)) * 100 * (w.weight / 100) else 0 end), 0)
      as weighted_score
  from public.academic_assessment_scores sc
  join public.academic_assessments a on a.id = sc.assessment_id and not a.on_result_sheet
  left join public.classes c on c.id = a.class_id
  left join public.assessment_weights w
    on w.active = true
   and w.level = c.level
   and w.assessment_type = a.assessment_type
  group by sc.student_id, a.academic_year_id, a.academic_term_id, a.class_id, a.subject_id
),
combined as (
  select * from sheet
  union all
  select l.*
  from legacy l
  where not exists (
    select 1 from sheet s
    where s.student_id = l.student_id
      and s.subject_id = l.subject_id
      and s.class_id is not distinct from l.class_id
      and s.academic_year_id is not distinct from l.academic_year_id
      and s.academic_term_id is not distinct from l.academic_term_id
  )
)
select
  b.student_id,
  b.academic_year_id,
  b.academic_term_id,
  b.class_id,
  c.level as class_level,
  b.subject_id,
  sub.name as subject_name,
  round(b.weighted_score, 2) as weighted_score,
  gs.grade
from combined b
join public.subjects sub on sub.id = b.subject_id
left join public.classes c on c.id = b.class_id
left join public.grading_scales gs
  on gs.active = true
 and gs.level = c.level
 and round(b.weighted_score, 2) between gs.min_score and gs.max_score;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Welfare criteria and ratings
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.welfare_criteria (
  id uuid primary key default gen_random_uuid(),
  level public.school_level not null,
  name text not null,
  description text,
  -- rating: class teacher rates 1-5. attendance/punctuality/uniform/conduct: worked out from the welfare records.
  source text not null check (source in ('rating', 'attendance', 'punctuality', 'uniform', 'conduct')),
  max_points numeric(6,2) not null check (max_points > 0),
  position int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (level, name)
);

alter table public.welfare_criteria enable row level security;

drop policy if exists welfare_criteria_select on public.welfare_criteria;
create policy welfare_criteria_select
  on public.welfare_criteria
  for select
  to authenticated
  using (true);

drop policy if exists welfare_criteria_admin_all on public.welfare_criteria;
create policy welfare_criteria_admin_all
  on public.welfare_criteria
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Default criteria for every level (100 points). Admins can change them under Welfare -> Welfare criteria.
insert into public.welfare_criteria (level, name, description, source, max_points, position)
select lvl, d.name, d.description, d.source, d.max_points, d.position
from unnest(array['creche', 'primary', 'secondary']::public.school_level[]) as lvl
cross join (
  values
    ('Attendance', 'Days present out of the days attendance was taken this term.', 'attendance', 20, 1),
    ('Punctuality', 'Days on time out of the days present (from "late" attendance marks).', 'punctuality', 10, 2),
    ('Uniform & appearance', 'Uniform checks passed out of the checks done this term.', 'uniform', 10, 3),
    ('Conduct', 'Starts full; discipline records and incidents take points off by severity.', 'conduct', 15, 4),
    ('Neatness', 'Rated 1-5 by the class teacher.', 'rating', 5, 5),
    ('Politeness & respect', 'Rated 1-5 by the class teacher.', 'rating', 10, 6),
    ('Honesty', 'Rated 1-5 by the class teacher.', 'rating', 5, 7),
    ('Cooperation & relationship with others', 'Rated 1-5 by the class teacher.', 'rating', 10, 8),
    ('Attentiveness & self-control', 'Rated 1-5 by the class teacher.', 'rating', 5, 9),
    ('Leadership & responsibility', 'Rated 1-5 by the class teacher.', 'rating', 5, 10),
    ('Participation (sports, clubs, crafts)', 'Rated 1-5 by the class teacher.', 'rating', 5, 11)
) as d(name, description, source, max_points, position)
on conflict (level, name) do nothing;

create table if not exists public.welfare_ratings (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  academic_year_id uuid references public.academic_years(id) on delete set null,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  class_id uuid references public.classes(id) on delete set null,
  criterion_id uuid not null references public.welfare_criteria(id) on delete cascade,
  rating int not null check (rating between 1 and 5),
  rated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (student_id, academic_term_id, criterion_id)
);

create index if not exists welfare_ratings_class_term_idx on public.welfare_ratings(class_id, academic_term_id);

alter table public.welfare_ratings enable row level security;

-- Admins and non-teaching staff: everything. Teachers: the classes they are class teacher of.
drop policy if exists welfare_ratings_staff_all on public.welfare_ratings;
create policy welfare_ratings_staff_all
  on public.welfare_ratings
  for all
  to authenticated
  using (
    public.is_admin()
    or (public.is_staff() and public.current_role() <> 'teacher')
    or public.teacher_has_class(class_id)
  )
  with check (
    public.is_admin()
    or (public.is_staff() and public.current_role() <> 'teacher')
    or public.teacher_has_class(class_id)
  );

drop policy if exists welfare_ratings_portal_select on public.welfare_ratings;
create policy welfare_ratings_portal_select
  on public.welfare_ratings
  for select
  to authenticated
  using (
    exists (
      select 1 from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid() and sg.student_id = welfare_ratings.student_id
    )
    or exists (
      select 1 from public.student_user_links sul
      where sul.user_id = auth.uid() and sul.student_id = welfare_ratings.student_id
    )
  );

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Report card comments
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.report_card_comments (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  academic_year_id uuid references public.academic_years(id) on delete set null,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  class_id uuid references public.classes(id) on delete set null,
  class_teacher_comment text,
  head_comment text,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (student_id, academic_term_id)
);

alter table public.report_card_comments enable row level security;

drop policy if exists report_card_comments_staff_all on public.report_card_comments;
create policy report_card_comments_staff_all
  on public.report_card_comments
  for all
  to authenticated
  using (public.is_admin() or public.teacher_has_class(class_id))
  with check (public.is_admin() or public.teacher_has_class(class_id));

drop policy if exists report_card_comments_portal_select on public.report_card_comments;
create policy report_card_comments_portal_select
  on public.report_card_comments
  for select
  to authenticated
  using (
    exists (
      select 1 from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid() and sg.student_id = report_card_comments.student_id
    )
    or exists (
      select 1 from public.student_user_links sul
      where sul.user_id = auth.uid() and sul.student_id = report_card_comments.student_id
    )
  );

-- Only admins write the head teacher's comment.
create or replace function public.report_card_comments_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    if tg_op = 'INSERT' and new.head_comment is not null then
      raise exception 'Only an admin can write the head teacher''s comment';
    end if;
    if tg_op = 'UPDATE' and new.head_comment is distinct from old.head_comment then
      raise exception 'Only an admin can write the head teacher''s comment';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists report_card_comments_guard on public.report_card_comments;
create trigger report_card_comments_guard
  before insert or update on public.report_card_comments
  for each row execute function public.report_card_comments_guard();

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Merging subjects and classes keeps sheet columns, layouts, welfare ratings and comments
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.merge_subjects_unchecked(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
set search_path = public
as $$
declare
  src_assessment record;
  match_id uuid;
  moved_assessments int := 0;
  combined_assessments int := 0;
  moved_tests int := 0;
begin
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different subjects to merge';
  end if;
  -- Moves results without changing any score, so locked (final/published) sheets may be moved. Every move is still
  -- recorded in result_audit_log (20261023_result_audit.sql).
  perform set_config('app.result_lock_bypass', 'on', true);
  if not exists (select 1 from public.subjects where id = p_source) then
    raise exception 'The subject to remove no longer exists';
  end if;
  if not exists (select 1 from public.subjects where id = p_target) then
    raise exception 'The subject to keep no longer exists';
  end if;

  for src_assessment in
    select * from public.academic_assessments where subject_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.subject_id = p_target
      and a.class_id is not distinct from src_assessment.class_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.on_result_sheet = src_assessment.on_result_sheet
      -- Sheet columns match by name (several columns can be of the same kind); older assessments by type.
      and case
        when src_assessment.on_result_sheet then lower(coalesce(a.title, '')) = lower(coalesce(src_assessment.title, ''))
        else a.assessment_type = src_assessment.assessment_type
      end
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set subject_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.exam_tests set subject_id = p_target where subject_id = p_source;
  get diagnostics moved_tests = row_count;

  insert into public.class_subjects (class_id, subject_id)
  select cs.class_id, p_target from public.class_subjects cs where cs.subject_id = p_source
  on conflict do nothing;

  insert into public.teacher_subject_assignments (teacher_id, class_id, subject_id, active)
  select tsa.teacher_id, tsa.class_id, p_target, tsa.active
  from public.teacher_subject_assignments tsa
  where tsa.subject_id = p_source
  on conflict (teacher_id, class_id, subject_id) do update
    set active = public.teacher_subject_assignments.active or excluded.active;

  -- Saved result-sheet layouts follow the subject unless the kept subject already has one for the same scope.
  update public.result_layouts l
  set subject_id = p_target
  where l.subject_id = p_source
    and not exists (
      select 1 from public.result_layouts t
      where t.subject_id = p_target
        and t.class_id is not distinct from l.class_id
        and t.level is not distinct from l.level
    );

  update public.subjects t
  set active = t.active or s.active
  from public.subjects s
  where t.id = p_target and s.id = p_source;

  delete from public.subjects where id = p_source;

  return jsonb_build_object(
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments,
    'moved_tests', moved_tests
  );
end;
$$;

revoke all on function public.merge_subjects_unchecked(uuid, uuid) from public, anon, authenticated;

create or replace function public.merge_classes(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target_level public.school_level;
  src_assessment record;
  match_id uuid;
  moved_students int := 0;
  moved_assessments int := 0;
  combined_assessments int := 0;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can merge classes';
  end if;
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different classes to merge';
  end if;
  -- Moves results without changing any score, so locked (final/published) sheets may be moved. Every move is still
  -- recorded in result_audit_log (20261023_result_audit.sql).
  perform set_config('app.result_lock_bypass', 'on', true);
  if not exists (select 1 from public.classes where id = p_source) then
    raise exception 'The class to remove no longer exists';
  end if;
  select level into target_level from public.classes where id = p_target;
  if target_level is null then
    raise exception 'The class to keep no longer exists';
  end if;

  if exists (
    select 1
    from public.fee_schedules s
    join public.fee_schedules t
      on t.class_id = p_target
     and t.academic_year_id = s.academic_year_id
     and t.academic_term_id is not distinct from s.academic_term_id
    where s.class_id = p_source
  ) then
    raise exception 'Both classes have a fee schedule for the same year and term. Delete or fix the duplicate fee schedule first, then merge.';
  end if;

  update public.students set class_id = p_target, level = target_level where class_id = p_source;
  get diagnostics moved_students = row_count;

  update public.fee_schedules set class_id = p_target where class_id = p_source;

  for src_assessment in
    select * from public.academic_assessments where class_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.class_id = p_target
      and a.subject_id is not distinct from src_assessment.subject_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.on_result_sheet = src_assessment.on_result_sheet
      -- Sheet columns match by name (several columns can be of the same kind); older assessments by type.
      and case
        when src_assessment.on_result_sheet then lower(coalesce(a.title, '')) = lower(coalesce(src_assessment.title, ''))
        else a.assessment_type = src_assessment.assessment_type
      end
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set class_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.student_attendance set class_id = p_target where class_id = p_source;
  update public.exam_test_sessions set class_id = p_target where class_id = p_source;

  update public.result_publications p
  set class_id = p_target
  where p.class_id = p_source
    and not exists (
      select 1
      from public.result_publications t
      where t.class_id = p_target
        and t.scope = p.scope
        and t.academic_year_id is not distinct from p.academic_year_id
        and t.academic_term_id is not distinct from p.academic_term_id
        and t.level is not distinct from p.level
    );
  delete from public.result_publications where class_id = p_source;

  insert into public.class_subjects (class_id, subject_id)
  select p_target, cs.subject_id from public.class_subjects cs where cs.class_id = p_source
  on conflict do nothing;

  insert into public.teacher_class_assignments (teacher_id, class_id, active)
  select tca.teacher_id, p_target, tca.active from public.teacher_class_assignments tca where tca.class_id = p_source
  on conflict (teacher_id, class_id) do update
    set active = public.teacher_class_assignments.active or excluded.active;

  insert into public.teacher_subject_assignments (teacher_id, class_id, subject_id, active)
  select tsa.teacher_id, p_target, tsa.subject_id, tsa.active
  from public.teacher_subject_assignments tsa
  where tsa.class_id = p_source
  on conflict (teacher_id, class_id, subject_id) do update
    set active = public.teacher_subject_assignments.active or excluded.active;

  update public.welfare_ratings set class_id = p_target where class_id = p_source;
  update public.report_card_comments set class_id = p_target where class_id = p_source;
  update public.result_layouts l
  set class_id = p_target
  where l.class_id = p_source
    and not exists (
      select 1 from public.result_layouts t
      where t.class_id = p_target
        and t.subject_id is not distinct from l.subject_id
        and t.level is not distinct from l.level
    );

  update public.classes t
  set active = t.active or s.active
  from public.classes s
  where t.id = p_target and s.id = p_source;

  delete from public.classes where id = p_source;

  return jsonb_build_object(
    'moved_students', moved_students,
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments
  );
end;
$$;

revoke all on function public.merge_classes(uuid, uuid) from public, anon;
grant execute on function public.merge_classes(uuid, uuid) to authenticated;

-- Result integrity: locks and audit log (see docs/migrations/20261023_result_audit.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- Audit log
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor_id uuid,
  actor_name text,
  actor_role text,
  action text not null,
  class_id uuid,
  subject_id uuid,
  academic_term_id uuid,
  assessment_id uuid,
  student_id uuid,
  criterion_id uuid,
  column_label text,
  old_value numeric,
  new_value numeric,
  reason text,
  detail jsonb
);

create index if not exists result_audit_log_sheet_idx on public.result_audit_log(class_id, academic_term_id, at desc);
create index if not exists result_audit_log_student_idx on public.result_audit_log(student_id, at desc);
create index if not exists result_audit_log_at_idx on public.result_audit_log(at desc);

alter table public.result_audit_log enable row level security;

-- Read: admins only. No insert/update/delete policies, so signed-in users can never write to it directly.
drop policy if exists result_audit_log_admin_select on public.result_audit_log;
create policy result_audit_log_admin_select
  on public.result_audit_log
  for select
  to authenticated
  using (public.is_admin());

revoke insert, update, delete, truncate on public.result_audit_log from anon, authenticated;

-- Internal: writes one log entry with the signed-in person's name and role as they are right now.
create or replace function public.log_result_event(
  p_action text,
  p_class uuid,
  p_subject uuid,
  p_term uuid,
  p_assessment uuid default null,
  p_student uuid default null,
  p_criterion uuid default null,
  p_label text default null,
  p_old numeric default null,
  p_new numeric default null,
  p_reason text default null,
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
  who_role text;
begin
  if who is not null then
    select coalesce(p.full_name, p.email), p.role::text into who_name, who_role from public.profiles p where p.id = who;
  end if;
  insert into public.result_audit_log (
    actor_id, actor_name, actor_role, action, class_id, subject_id, academic_term_id, assessment_id, student_id,
    criterion_id, column_label, old_value, new_value, reason, detail
  )
  values (
    who, coalesce(who_name, case when who is null then 'System' end), who_role, p_action, p_class, p_subject, p_term,
    p_assessment, p_student, p_criterion, p_label, p_old, p_new, p_reason, p_detail
  );
end;
$$;

revoke all on function public.log_result_event(text, uuid, uuid, uuid, uuid, uuid, uuid, text, numeric, numeric, text, jsonb)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Locks
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_sheet_locks (
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  locked_at timestamptz not null default now(),
  locked_by uuid references auth.users(id) on delete set null,
  primary key (class_id, subject_id, academic_term_id)
);

alter table public.result_sheet_locks enable row level security;

-- Read by staff; written only through submit_result_sheet / unlock_result_sheet below.
drop policy if exists result_sheet_locks_staff_select on public.result_sheet_locks;
create policy result_sheet_locks_staff_select
  on public.result_sheet_locks
  for select
  to authenticated
  using (public.is_staff());

create or replace function public.result_term_published(p_class uuid, p_term uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.result_publications
    where scope = 'term_results' and class_id = p_class and academic_term_id = p_term
  );
$$;

create or replace function public.result_sheet_locked(p_class uuid, p_subject uuid, p_term uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
      select 1 from public.result_sheet_locks
      where class_id = p_class and subject_id = p_subject and academic_term_id = p_term
    )
    or public.result_term_published(p_class, p_term);
$$;

grant execute on function public.result_term_published(uuid, uuid) to authenticated;
grant execute on function public.result_sheet_locked(uuid, uuid, uuid) to authenticated;

-- Merging duplicate subjects/classes moves locked results without changing any score; it sets this flag.
create or replace function public.result_lock_bypassed()
returns boolean
language sql
stable
as $$
  select coalesce(current_setting('app.result_lock_bypass', true), '') = 'on';
$$;

create or replace function public.submit_result_sheet(p_class uuid, p_subject uuid, p_term uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (coalesce(public.is_admin(), false) or coalesce(public.teacher_teaches(p_class, p_subject), false)) then
    raise exception 'Only the subject''s teacher or an admin can submit this result sheet';
  end if;
  if not exists (
    select 1 from public.academic_assessments
    where class_id = p_class and subject_id = p_subject and academic_term_id = p_term and on_result_sheet
  ) then
    raise exception 'This result sheet has no columns yet';
  end if;
  insert into public.result_sheet_locks (class_id, subject_id, academic_term_id, locked_by)
  values (p_class, p_subject, p_term, auth.uid())
  on conflict do nothing;
  if found then
    perform public.log_result_event('sheet_submitted', p_class, p_subject, p_term);
  end if;
end;
$$;

create or replace function public.unlock_result_sheet(p_class uuid, p_subject uuid, p_term uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only an admin can unlock a result sheet';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Give a reason for unlocking (it is kept in the audit log)';
  end if;
  if public.result_term_published(p_class, p_term) then
    raise exception 'These results are published. Unpublish the report cards (with a reason) before unlocking a sheet.';
  end if;
  delete from public.result_sheet_locks where class_id = p_class and subject_id = p_subject and academic_term_id = p_term;
  perform public.log_result_event('sheet_unlocked', p_class, p_subject, p_term, p_reason => btrim(p_reason));
end;
$$;

create or replace function public.unpublish_term_results(p_class uuid, p_term uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only an admin can unpublish report cards';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Give a reason for unpublishing (it is kept in the audit log)';
  end if;
  perform set_config('app.result_unpublish_reason', btrim(p_reason), true);
  delete from public.result_publications where scope = 'term_results' and class_id = p_class and academic_term_id = p_term;
end;
$$;

revoke all on function public.submit_result_sheet(uuid, uuid, uuid) from public, anon;
revoke all on function public.unlock_result_sheet(uuid, uuid, uuid, text) from public, anon;
revoke all on function public.unpublish_term_results(uuid, uuid, text) from public, anon;
grant execute on function public.submit_result_sheet(uuid, uuid, uuid) to authenticated;
grant execute on function public.unlock_result_sheet(uuid, uuid, uuid, text) to authenticated;
grant execute on function public.unpublish_term_results(uuid, uuid, text) to authenticated;

-- Teachers may publish their class; only admins may unpublish (through unpublish_term_results, with a reason).
drop policy if exists result_publications_staff_all on public.result_publications;
drop policy if exists result_publications_staff_write on public.result_publications;
create policy result_publications_staff_write
  on public.result_publications
  for insert
  to authenticated
  with check (
    public.is_admin()
    or (public.is_staff() and public.current_role() <> 'teacher')
    or public.teacher_has_class(class_id)
  );

drop policy if exists result_publications_staff_update on public.result_publications;
create policy result_publications_staff_update
  on public.result_publications
  for update
  to authenticated
  using (public.is_admin() or (public.is_staff() and public.current_role() <> 'teacher') or public.teacher_has_class(class_id))
  with check (public.is_admin() or (public.is_staff() and public.current_role() <> 'teacher') or public.teacher_has_class(class_id));

drop policy if exists result_publications_admin_delete on public.result_publications;
create policy result_publications_admin_delete
  on public.result_publications
  for delete
  to authenticated
  using (public.is_admin());

-- ---------------------------------------------------------------------------------------------------------------
-- Triggers: refuse changes to locked results, and record every change
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.academic_scores_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
  assessment uuid := case when tg_op = 'DELETE' then old.assessment_id else new.assessment_id end;
  detail jsonb;
begin
  select id, class_id, subject_id, academic_term_id, title, assessment_type, on_result_sheet
  into a
  from public.academic_assessments
  where id = assessment;

  -- The column itself is being deleted: academic_assessments_guard already checked the lock and logged the scores.
  if not found then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if a.on_result_sheet and not public.result_lock_bypassed()
     and public.result_sheet_locked(a.class_id, a.subject_id, a.academic_term_id) then
    raise exception 'This result sheet is locked (submitted as final or published). An admin must unlock it, giving a reason, before scores can change.';
  end if;

  -- A score moved to another column must not leave a locked sheet either.
  if tg_op = 'UPDATE' and new.assessment_id <> old.assessment_id and not public.result_lock_bypassed() and exists (
    select 1 from public.academic_assessments o
    where o.id = old.assessment_id and o.on_result_sheet
      and public.result_sheet_locked(o.class_id, o.subject_id, o.academic_term_id)
  ) then
    raise exception 'This result sheet is locked (submitted as final or published). An admin must unlock it, giving a reason, before scores can change.';
  end if;

  if tg_op = 'UPDATE' and new.score is not distinct from old.score and new.student_id = old.student_id
     and new.assessment_id = old.assessment_id then
    return new; -- same score saved again (e.g. a CBT re-import): nothing to record
  end if;

  -- An upsert of a score that already exists fires this insert trigger first, then becomes an update (which is
  -- recorded by the update trigger). Only record genuinely new scores here.
  if tg_op = 'INSERT' and exists (
    select 1 from public.academic_assessment_scores x
    where x.assessment_id = new.assessment_id and x.student_id = new.student_id
  ) then
    return new;
  end if;

  if tg_op <> 'DELETE' and new.remarks is not null then
    detail := jsonb_build_object('remarks', new.remarks);
  end if;
  if public.result_lock_bypassed() then
    detail := coalesce(detail, '{}'::jsonb) || jsonb_build_object('via', 'merge');
  end if;

  perform public.log_result_event(
    case tg_op when 'INSERT' then 'score_added' when 'UPDATE' then 'score_changed' else 'score_deleted' end,
    a.class_id, a.subject_id, a.academic_term_id, a.id,
    case when tg_op = 'DELETE' then old.student_id else new.student_id end,
    null,
    coalesce(a.title, a.assessment_type),
    case when tg_op = 'INSERT' then null else old.score end,
    case when tg_op = 'DELETE' then null else new.score end,
    null,
    detail
  );
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

drop trigger if exists academic_scores_guard on public.academic_assessment_scores;
create trigger academic_scores_guard
  before insert or update or delete on public.academic_assessment_scores
  for each row execute function public.academic_scores_guard();

create or replace function public.academic_assessments_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  sc record;
  changed boolean;
begin
  if not public.result_lock_bypassed() then
    if tg_op <> 'INSERT' and old.on_result_sheet
       and public.result_sheet_locked(old.class_id, old.subject_id, old.academic_term_id) then
      raise exception 'This result sheet is locked (submitted as final or published). An admin must unlock it, giving a reason, before its columns can change.';
    end if;
    if tg_op <> 'DELETE' and new.on_result_sheet
       and public.result_sheet_locked(new.class_id, new.subject_id, new.academic_term_id) then
      raise exception 'This result sheet is locked (submitted as final or published). An admin must unlock it, giving a reason, before its columns can change.';
    end if;
  end if;

  if tg_op = 'INSERT' then
    perform public.log_result_event('column_added', new.class_id, new.subject_id, new.academic_term_id, new.id,
      p_label => coalesce(new.title, new.assessment_type), p_new => new.max_score);
    return new;
  end if;

  if tg_op = 'DELETE' then
    -- Record each score lost with the column, then the column.
    for sc in select student_id, score from public.academic_assessment_scores where assessment_id = old.id loop
      perform public.log_result_event('score_deleted', old.class_id, old.subject_id, old.academic_term_id, old.id, sc.student_id,
        p_label => coalesce(old.title, old.assessment_type), p_old => sc.score, p_detail => jsonb_build_object('because', 'column removed'));
    end loop;
    perform public.log_result_event('column_removed', old.class_id, old.subject_id, old.academic_term_id, old.id,
      p_label => coalesce(old.title, old.assessment_type), p_old => old.max_score);
    return old;
  end if;

  changed := new.title is distinct from old.title
    or new.max_score is distinct from old.max_score
    or new.component_group is distinct from old.component_group
    or new.class_id is distinct from old.class_id
    or new.subject_id is distinct from old.subject_id
    or new.academic_term_id is distinct from old.academic_term_id;
  if changed then
    perform public.log_result_event('column_changed', new.class_id, new.subject_id, new.academic_term_id, new.id,
      p_label => coalesce(new.title, new.assessment_type), p_old => old.max_score, p_new => new.max_score,
      p_detail => jsonb_strip_nulls(jsonb_build_object(
        'old_title', case when new.title is distinct from old.title then old.title end,
        'old_class_id', case when new.class_id is distinct from old.class_id then old.class_id end,
        'old_subject_id', case when new.subject_id is distinct from old.subject_id then old.subject_id end,
        'via', case when public.result_lock_bypassed() then 'merge' end
      )));
  end if;
  return new;
end;
$$;

drop trigger if exists academic_assessments_guard on public.academic_assessments;
create trigger academic_assessments_guard
  before insert or update or delete on public.academic_assessments
  for each row execute function public.academic_assessments_guard();

create or replace function public.welfare_ratings_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.welfare_ratings%rowtype := case when tg_op = 'DELETE' then old else new end;
  label text;
begin
  if not public.result_lock_bypassed() and (
    public.result_term_published(r.class_id, r.academic_term_id)
    or (tg_op = 'UPDATE' and public.result_term_published(old.class_id, old.academic_term_id))
  ) then
    raise exception 'These report cards are published, so welfare ratings are locked. An admin must unpublish them (giving a reason) first.';
  end if;
  if tg_op = 'UPDATE' and new.rating is not distinct from old.rating then
    return new;
  end if;
  -- An upsert of an existing rating fires this insert trigger first, then becomes an update (recorded then).
  if tg_op = 'INSERT' and exists (
    select 1 from public.welfare_ratings x
    where x.student_id = new.student_id and x.academic_term_id = new.academic_term_id and x.criterion_id = new.criterion_id
  ) then
    return new;
  end if;
  select name into label from public.welfare_criteria where id = r.criterion_id;
  perform public.log_result_event(
    case tg_op when 'INSERT' then 'rating_added' when 'UPDATE' then 'rating_changed' else 'rating_deleted' end,
    r.class_id, null, r.academic_term_id, null, r.student_id, r.criterion_id, label,
    case when tg_op = 'INSERT' then null else old.rating end,
    case when tg_op = 'DELETE' then null else new.rating end
  );
  return r;
end;
$$;

drop trigger if exists welfare_ratings_guard on public.welfare_ratings;
create trigger welfare_ratings_guard
  before insert or update or delete on public.welfare_ratings
  for each row execute function public.welfare_ratings_guard();

create or replace function public.result_publications_log()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(new.scope, old.scope) <> 'term_results' then
    return null;
  end if;
  if tg_op = 'DELETE' then
    perform public.log_result_event('unpublished', old.class_id, null, old.academic_term_id,
      p_reason => nullif(current_setting('app.result_unpublish_reason', true), ''));
  else
    perform public.log_result_event(case when tg_op = 'INSERT' then 'published' else 'republished' end,
      new.class_id, null, new.academic_term_id);
  end if;
  return null;
end;
$$;

drop trigger if exists result_publications_log on public.result_publications;
create trigger result_publications_log
  after insert or update or delete on public.result_publications
  for each row execute function public.result_publications_log();

-- Correction requests and teachers' results history (see docs/migrations/20261024_result_corrections.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- Requests
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.result_correction_requests (
  id uuid primary key default gen_random_uuid(),
  ref bigint generated always as identity,
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  reason text not null check (length(btrim(reason)) >= 5),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  requested_by uuid references auth.users(id) on delete set null,
  requested_by_name text,
  requested_at timestamptz not null default now(),
  decided_by uuid references auth.users(id) on delete set null,
  decided_by_name text,
  decided_at timestamptz,
  decision_note text
);

create index if not exists result_correction_requests_status_idx on public.result_correction_requests(status, requested_at desc);
create index if not exists result_correction_requests_sheet_idx on public.result_correction_requests(class_id, subject_id, academic_term_id);

create table if not exists public.result_correction_items (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.result_correction_requests(id) on delete cascade,
  assessment_id uuid not null references public.academic_assessments(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  column_label text,
  old_score numeric,
  new_score numeric,
  unique (request_id, assessment_id, student_id)
);

alter table public.result_correction_requests enable row level security;
alter table public.result_correction_items enable row level security;

-- Read: admins, the person who asked, and teachers of that subject in that class. Written only through the
-- functions below.
drop policy if exists result_correction_requests_select on public.result_correction_requests;
create policy result_correction_requests_select
  on public.result_correction_requests
  for select
  to authenticated
  using (
    public.is_admin()
    or requested_by = auth.uid()
    or public.teacher_teaches(class_id, subject_id)
  );

drop policy if exists result_correction_items_select on public.result_correction_items;
create policy result_correction_items_select
  on public.result_correction_items
  for select
  to authenticated
  using (exists (select 1 from public.result_correction_requests r where r.id = request_id));

revoke insert, update, delete, truncate on public.result_correction_requests, public.result_correction_items from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Approved corrections pass the lock; the log records them as corrections with the request's reason
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.result_lock_bypassed()
returns boolean
language sql
stable
as $$
  select coalesce(current_setting('app.result_lock_bypass', true), '') in ('on', 'correction');
$$;

create or replace function public.academic_scores_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  a record;
  assessment uuid := case when tg_op = 'DELETE' then old.assessment_id else new.assessment_id end;
  detail jsonb;
  bypass text := coalesce(current_setting('app.result_lock_bypass', true), '');
begin
  select id, class_id, subject_id, academic_term_id, title, assessment_type, on_result_sheet
  into a
  from public.academic_assessments
  where id = assessment;

  -- The column itself is being deleted: academic_assessments_guard already checked the lock and logged the scores.
  if not found then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if a.on_result_sheet and not public.result_lock_bypassed()
     and public.result_sheet_locked(a.class_id, a.subject_id, a.academic_term_id) then
    raise exception 'This result sheet is locked (submitted as final or published). Send a correction request to an admin instead.';
  end if;

  -- A score moved to another column must not leave a locked sheet either.
  if tg_op = 'UPDATE' and new.assessment_id <> old.assessment_id and not public.result_lock_bypassed() and exists (
    select 1 from public.academic_assessments o
    where o.id = old.assessment_id and o.on_result_sheet
      and public.result_sheet_locked(o.class_id, o.subject_id, o.academic_term_id)
  ) then
    raise exception 'This result sheet is locked (submitted as final or published). Send a correction request to an admin instead.';
  end if;

  if tg_op = 'UPDATE' and new.score is not distinct from old.score and new.student_id = old.student_id
     and new.assessment_id = old.assessment_id then
    return new; -- same score saved again (e.g. a CBT re-import): nothing to record
  end if;

  -- An upsert of a score that already exists fires this insert trigger first, then becomes an update (which is
  -- recorded by the update trigger). Only record genuinely new scores here.
  if tg_op = 'INSERT' and exists (
    select 1 from public.academic_assessment_scores x
    where x.assessment_id = new.assessment_id and x.student_id = new.student_id
  ) then
    return new;
  end if;

  if tg_op <> 'DELETE' and new.remarks is not null then
    detail := jsonb_build_object('remarks', new.remarks);
  end if;
  if bypass = 'on' then
    detail := coalesce(detail, '{}'::jsonb) || jsonb_build_object('via', 'merge');
  elsif bypass = 'correction' then
    detail := coalesce(detail, '{}'::jsonb) || jsonb_build_object(
      'via', 'correction',
      'request_ref', nullif(current_setting('app.correction_request_ref', true), '')
    );
  end if;

  perform public.log_result_event(
    case tg_op when 'INSERT' then 'score_added' when 'UPDATE' then 'score_changed' else 'score_deleted' end,
    a.class_id, a.subject_id, a.academic_term_id, a.id,
    case when tg_op = 'DELETE' then old.student_id else new.student_id end,
    null,
    coalesce(a.title, a.assessment_type),
    case when tg_op = 'INSERT' then null else old.score end,
    case when tg_op = 'DELETE' then null else new.score end,
    case when bypass = 'correction' then nullif(current_setting('app.result_change_reason', true), '') end,
    detail
  );
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

-- Welfare ratings saved again with an upsert are recorded once (as a change), not twice.
create or replace function public.welfare_ratings_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.welfare_ratings%rowtype := case when tg_op = 'DELETE' then old else new end;
  label text;
begin
  if not public.result_lock_bypassed() and (
    public.result_term_published(r.class_id, r.academic_term_id)
    or (tg_op = 'UPDATE' and public.result_term_published(old.class_id, old.academic_term_id))
  ) then
    raise exception 'These report cards are published, so welfare ratings are locked. An admin must unpublish them (giving a reason) first.';
  end if;
  if tg_op = 'UPDATE' and new.rating is not distinct from old.rating then
    return new;
  end if;
  -- An upsert of an existing rating fires this insert trigger first, then becomes an update (recorded then).
  if tg_op = 'INSERT' and exists (
    select 1 from public.welfare_ratings x
    where x.student_id = new.student_id and x.academic_term_id = new.academic_term_id and x.criterion_id = new.criterion_id
  ) then
    return new;
  end if;
  select name into label from public.welfare_criteria where id = r.criterion_id;
  perform public.log_result_event(
    case tg_op when 'INSERT' then 'rating_added' when 'UPDATE' then 'rating_changed' else 'rating_deleted' end,
    r.class_id, null, r.academic_term_id, null, r.student_id, r.criterion_id, label,
    case when tg_op = 'INSERT' then null else old.rating end,
    case when tg_op = 'DELETE' then null else new.rating end
  );
  return r;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Functions
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.staff_display_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(full_name, email) from public.profiles where id = auth.uid();
$$;

-- p_items: [{"assessment_id": "...", "student_id": "...", "new_score": 17}] (new_score null = clear the score).
create or replace function public.request_result_correction(
  p_class uuid,
  p_subject uuid,
  p_term uuid,
  p_reason text,
  p_items jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  req uuid;
  req_ref bigint;
  item jsonb;
  col record;
  current_score numeric;
  wanted numeric;
  n int := 0;
begin
  if not (coalesce(public.is_admin(), false) or coalesce(public.teacher_teaches(p_class, p_subject), false)) then
    raise exception 'Only the subject''s teacher or an admin can ask for a correction';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Explain why the scores need correcting (e.g. what was mis-keyed)';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Change at least one score to request a correction';
  end if;
  if jsonb_array_length(p_items) > 200 then
    raise exception 'Too many changes in one request';
  end if;

  insert into public.result_correction_requests (class_id, subject_id, academic_term_id, reason, requested_by, requested_by_name)
  values (p_class, p_subject, p_term, btrim(p_reason), auth.uid(), public.staff_display_name())
  returning id, ref into req, req_ref;

  for item in select * from jsonb_array_elements(p_items) loop
    select id, title, assessment_type, max_score into col
    from public.academic_assessments
    where id = (item->>'assessment_id')::uuid
      and class_id = p_class and subject_id = p_subject and academic_term_id = p_term and on_result_sheet;
    if not found then
      raise exception 'A score in the request is not on this result sheet';
    end if;
    if not exists (select 1 from public.students where id = (item->>'student_id')::uuid) then
      raise exception 'A pupil in the request no longer exists';
    end if;

    wanted := nullif(item->>'new_score', '')::numeric;
    if wanted is not null and (wanted < 0 or wanted > col.max_score) then
      raise exception '% must be between 0 and %', coalesce(col.title, col.assessment_type), col.max_score;
    end if;
    select score into current_score
    from public.academic_assessment_scores
    where assessment_id = col.id and student_id = (item->>'student_id')::uuid;
    if current_score is not distinct from wanted then
      continue;
    end if;

    insert into public.result_correction_items (request_id, assessment_id, student_id, column_label, old_score, new_score)
    values (req, col.id, (item->>'student_id')::uuid, coalesce(col.title, col.assessment_type), current_score, wanted)
    on conflict (request_id, assessment_id, student_id) do update set new_score = excluded.new_score;
    n := n + 1;
  end loop;

  if n = 0 then
    raise exception 'None of the scores are different from what is on the sheet';
  end if;

  perform public.log_result_event('correction_requested', p_class, p_subject, p_term,
    p_reason => btrim(p_reason), p_detail => jsonb_build_object('request_ref', req_ref, 'changes', n));
  return req;
end;
$$;

create or replace function public.decide_result_correction(p_request uuid, p_approve boolean, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.result_correction_requests%rowtype;
  it record;
  current_score numeric;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only an admin can approve or reject a correction request';
  end if;
  select * into r from public.result_correction_requests where id = p_request for update;
  if not found then
    raise exception 'That request no longer exists';
  end if;
  if r.status <> 'pending' then
    raise exception 'That request has already been %', r.status;
  end if;
  if not p_approve and length(btrim(coalesce(p_note, ''))) < 3 then
    raise exception 'Say why the request is rejected, so the teacher knows';
  end if;

  if p_approve then
    -- Refuse if anything changed since the teacher asked, so no score is overwritten unseen.
    for it in select * from public.result_correction_items where request_id = r.id loop
      select score into current_score
      from public.academic_assessment_scores
      where assessment_id = it.assessment_id and student_id = it.student_id;
      if current_score is distinct from it.old_score then
        raise exception 'A score in this request has changed since it was made (% is now %). Reject it and ask for a new request.',
          it.column_label, coalesce(current_score::text, 'empty');
      end if;
    end loop;

    perform set_config('app.result_lock_bypass', 'correction', true);
    perform set_config('app.result_change_reason',
      'Correction #' || r.ref || ': ' || r.reason || coalesce(' — approved: ' || nullif(btrim(p_note), ''), ''), true);
    perform set_config('app.correction_request_ref', r.ref::text, true);

    for it in select * from public.result_correction_items where request_id = r.id loop
      if it.new_score is null then
        delete from public.academic_assessment_scores where assessment_id = it.assessment_id and student_id = it.student_id;
      else
        insert into public.academic_assessment_scores (assessment_id, student_id, score, graded_by, remarks)
        values (it.assessment_id, it.student_id, it.new_score, r.requested_by, 'Correction #' || r.ref)
        on conflict (assessment_id, student_id) do update
          set score = excluded.score, graded_by = excluded.graded_by, remarks = excluded.remarks;
      end if;
    end loop;

    perform set_config('app.result_lock_bypass', '', true);
  end if;

  update public.result_correction_requests
  set status = case when p_approve then 'approved' else 'rejected' end,
      decided_by = auth.uid(),
      decided_by_name = public.staff_display_name(),
      decided_at = now(),
      decision_note = nullif(btrim(coalesce(p_note, '')), '')
  where id = r.id;

  perform public.log_result_event(case when p_approve then 'correction_approved' else 'correction_rejected' end,
    r.class_id, r.subject_id, r.academic_term_id,
    p_reason => nullif(btrim(coalesce(p_note, '')), ''), p_detail => jsonb_build_object('request_ref', r.ref));
end;
$$;

create or replace function public.withdraw_result_correction(p_request uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.result_correction_requests%rowtype;
begin
  select * into r from public.result_correction_requests where id = p_request for update;
  if not found or (r.requested_by is distinct from auth.uid() and not coalesce(public.is_admin(), false)) then
    raise exception 'You can only withdraw your own requests';
  end if;
  if r.status <> 'pending' then
    raise exception 'That request has already been %', r.status;
  end if;
  update public.result_correction_requests set status = 'withdrawn', decided_at = now() where id = r.id;
  perform public.log_result_event('correction_withdrawn', r.class_id, r.subject_id, r.academic_term_id,
    p_detail => jsonb_build_object('request_ref', r.ref));
end;
$$;

revoke all on function public.request_result_correction(uuid, uuid, uuid, text, jsonb) from public, anon;
revoke all on function public.decide_result_correction(uuid, boolean, text) from public, anon;
revoke all on function public.withdraw_result_correction(uuid) from public, anon;
grant execute on function public.request_result_correction(uuid, uuid, uuid, text, jsonb) to authenticated;
grant execute on function public.decide_result_correction(uuid, boolean, text) to authenticated;
grant execute on function public.withdraw_result_correction(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Teachers can read the history of what they teach
-- ---------------------------------------------------------------------------------------------------------------

drop policy if exists result_audit_log_admin_select on public.result_audit_log;
drop policy if exists result_audit_log_select on public.result_audit_log;
create policy result_audit_log_select
  on public.result_audit_log
  for select
  to authenticated
  using (
    public.is_admin()
    -- Subject teachers: their subject in their class. Class teachers: everything in their class (welfare,
    -- publishing and every subject).
    or (subject_id is not null and public.teacher_teaches(class_id, subject_id))
    or public.teacher_has_class(class_id)
  );

-- Messaging (see docs/migrations/20261025_messaging.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.chat_conversations (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('class_announcements', 'class_parents', 'direct')),
  class_id uuid references public.classes(id) on delete cascade,
  direct_kind text check (direct_kind in ('teacher_parent', 'parent_parent')),
  direct_key text unique,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  last_message_at timestamptz,
  constraint chat_conversations_shape check (
    (kind = 'direct' and class_id is null and direct_kind is not null and direct_key is not null)
    or (kind <> 'direct' and class_id is not null and direct_kind is null and direct_key is null)
  )
);

create unique index if not exists chat_conversations_class_kind_uidx on public.chat_conversations(kind, class_id) where class_id is not null;

create table if not exists public.chat_members (
  conversation_id uuid not null references public.chat_conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (conversation_id, user_id)
);

create index if not exists chat_members_user_idx on public.chat_members(user_id);

create table if not exists public.chat_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.chat_conversations(id) on delete cascade,
  sender_id uuid references auth.users(id) on delete set null,
  sender_name text,
  sender_label text,
  body text,
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  removal_kind text check (removal_kind in ('unsent', 'moderated')),
  constraint chat_messages_body check (
    (removed_at is null and body is not null and length(btrim(body)) between 1 and 2000)
    or (removed_at is not null and body is null)
  )
);

create index if not exists chat_messages_conversation_idx on public.chat_messages(conversation_id, created_at desc);
create index if not exists chat_messages_sender_idx on public.chat_messages(sender_id, created_at desc);

-- Originals of unsent / moderated messages. Admins only.
create table if not exists public.chat_message_archive (
  message_id uuid primary key references public.chat_messages(id) on delete cascade,
  body text not null,
  removal_kind text not null,
  removed_by uuid references auth.users(id) on delete set null,
  removed_at timestamptz not null default now(),
  reason text
);

create table if not exists public.chat_reads (
  conversation_id uuid not null references public.chat_conversations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  last_read_at timestamptz not null default now(),
  primary key (conversation_id, user_id)
);

create table if not exists public.chat_reports (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.chat_messages(id) on delete cascade,
  reported_by uuid references auth.users(id) on delete set null,
  reason text not null check (length(btrim(reason)) between 3 and 500),
  status text not null default 'open' check (status in ('open', 'resolved', 'dismissed')),
  created_at timestamptz not null default now(),
  resolved_by uuid references auth.users(id) on delete set null,
  resolved_at timestamptz,
  resolution_note text,
  unique (message_id, reported_by)
);

create table if not exists public.chat_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  -- Parents: may other parents in my children's classes message me privately?
  allow_parent_dm boolean not null default false,
  -- Teachers: when I usually reply (shown to parents; messages are never blocked).
  reply_from time not null default '08:00',
  reply_to time not null default '16:00',
  reply_weekdays_only boolean not null default true,
  updated_at timestamptz not null default now()
);

create table if not exists public.chat_blocks (
  blocker_id uuid not null references auth.users(id) on delete cascade,
  blocked_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id)
);

create table if not exists public.chat_mutes (
  class_id uuid not null references public.classes(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  muted_until timestamptz not null,
  muted_by uuid references auth.users(id) on delete set null,
  reason text,
  created_at timestamptz not null default now(),
  primary key (class_id, user_id)
);

-- ---------------------------------------------------------------------------------------------------------------
-- Who is who
-- ---------------------------------------------------------------------------------------------------------------

-- Classes a parent account has a current pupil in.
create or replace function public.chat_parent_class_ids(p_user uuid)
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select distinct s.class_id
  from public.guardian_user_links gul
  join public.student_guardians sg on sg.guardian_id = gul.guardian_id
  join public.students s on s.id = sg.student_id
  where gul.user_id = p_user
    and s.class_id is not null
    and s.status in ('enrolled', 'active');
$$;

-- Classes a teacher teaches: class teacher or a subject teacher.
create or replace function public.chat_teacher_class_ids(p_user uuid)
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select tca.class_id from public.teacher_class_assignments tca where tca.teacher_id = p_user and tca.active
  union
  select tsa.class_id from public.teacher_subject_assignments tsa where tsa.teacher_id = p_user and tsa.active;
$$;

create or replace function public.chat_role(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p.role::text in ('admin', 'super_admin') then 'admin'
    when p.role::text = 'teacher' then 'teacher'
    when exists (select 1 from public.guardian_user_links g where g.user_id = p_user) then 'parent'
    else 'none'
  end
  from public.profiles p
  where p.id = p_user;
$$;

create or replace function public.chat_is_class_teacher(p_user uuid, p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.teacher_class_assignments
    where teacher_id = p_user and class_id = p_class and active
  );
$$;

-- Name and a short context label, e.g. ("Mrs Adeyemi", "Parent of Tolu") or ("Mr Bello", "Teacher").
create or replace function public.chat_identity(p_user uuid, p_class uuid default null)
returns table (display_name text, label text)
language sql
stable
security definer
set search_path = public
as $$
  with r as (select public.chat_role(p_user) as role)
  select
    case
      when r.role = 'parent' then (
        select g.full_name from public.guardian_user_links gul join public.guardians g on g.id = gul.guardian_id
        where gul.user_id = p_user
      )
      else (select coalesce(p.full_name, 'Staff') from public.profiles p where p.id = p_user)
    end,
    case
      when r.role = 'admin' then 'School admin'
      when r.role = 'teacher' then 'Teacher'
      when r.role = 'parent' then coalesce(
        'Parent of ' || (
          select string_agg(distinct s.first_name, ', ')
          from public.guardian_user_links gul
          join public.student_guardians sg on sg.guardian_id = gul.guardian_id
          join public.students s on s.id = sg.student_id
          where gul.user_id = p_user
            and s.status in ('enrolled', 'active')
            and (p_class is null or s.class_id = p_class)
        ),
        'Parent'
      )
      else 'Member'
    end
  from r;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Access rules
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.chat_can_read(p_conversation uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.chat_conversations%rowtype;
  me uuid := auth.uid();
  my_role text;
begin
  if me is null then return false; end if;
  select * into c from public.chat_conversations where id = p_conversation;
  if not found then return false; end if;
  my_role := coalesce(public.chat_role(me), 'none');

  if c.kind = 'direct' then
    if exists (select 1 from public.chat_members where conversation_id = c.id and user_id = me) then
      return true;
    end if;
    -- Teacher-parent messages are a school record; parent-parent messages stay private.
    return my_role = 'admin' and c.direct_kind = 'teacher_parent';
  end if;

  if my_role = 'admin' then return true; end if;
  if my_role = 'teacher' then return c.class_id in (select public.chat_teacher_class_ids(me)); end if;
  if my_role = 'parent' then return c.class_id in (select public.chat_parent_class_ids(me)); end if;
  return false;
end;
$$;

create or replace function public.chat_dm_kind(p_target uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  my_role text := coalesce(public.chat_role(auth.uid()), 'none');
  their_role text := coalesce(public.chat_role(p_target), 'none');
begin
  if me is null or p_target is null or me = p_target then return null; end if;

  if my_role = 'admin' and their_role = 'parent' then return 'teacher_parent'; end if;
  if my_role = 'parent' and their_role = 'admin' then return null; end if; -- parents reach the school through teachers

  if my_role = 'teacher' and their_role = 'parent'
     and exists (select 1 from public.chat_teacher_class_ids(me) t where t in (select public.chat_parent_class_ids(p_target))) then
    return 'teacher_parent';
  end if;
  if my_role = 'parent' and their_role = 'teacher'
     and exists (select 1 from public.chat_parent_class_ids(me) c where c in (select public.chat_teacher_class_ids(p_target))) then
    return 'teacher_parent';
  end if;

  if my_role = 'parent' and their_role = 'parent'
     and exists (select 1 from public.chat_parent_class_ids(me) c where c in (select public.chat_parent_class_ids(p_target)))
     and coalesce((select allow_parent_dm from public.chat_settings where user_id = p_target), false)
     and not exists (
       select 1 from public.chat_blocks
       where (blocker_id = me and blocked_id = p_target) or (blocker_id = p_target and blocked_id = me)
     ) then
    return 'parent_parent';
  end if;
  return null;
end;
$$;

create or replace function public.chat_can_post(p_conversation uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.chat_conversations%rowtype;
  me uuid := auth.uid();
  my_role text;
  other uuid;
begin
  if me is null then return false; end if;
  select * into c from public.chat_conversations where id = p_conversation;
  if not found then return false; end if;
  my_role := coalesce(public.chat_role(me), 'none');

  if c.kind = 'class_announcements' then
    return my_role = 'admin' or (my_role = 'teacher' and c.class_id in (select public.chat_teacher_class_ids(me)));
  end if;

  if c.kind = 'class_parents' then
    if my_role = 'admin' then return true; end if;
    if my_role = 'teacher' then return c.class_id in (select public.chat_teacher_class_ids(me)); end if;
    return my_role = 'parent'
      and c.class_id in (select public.chat_parent_class_ids(me))
      and not exists (select 1 from public.chat_mutes m where m.class_id = c.class_id and m.user_id = me and m.muted_until > now());
  end if;

  -- Direct: still a member, and the relationship still holds (e.g. the teacher still teaches the child's class).
  if not exists (select 1 from public.chat_members where conversation_id = c.id and user_id = me) then return false; end if;
  select user_id into other from public.chat_members where conversation_id = c.id and user_id <> me limit 1;
  return coalesce(other is not null and public.chat_dm_kind(other) = c.direct_kind, false);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Row level security (writes go through the functions below, or the insert trigger)
-- ---------------------------------------------------------------------------------------------------------------

alter table public.chat_conversations enable row level security;
alter table public.chat_members enable row level security;
alter table public.chat_messages enable row level security;
alter table public.chat_message_archive enable row level security;
alter table public.chat_reads enable row level security;
alter table public.chat_reports enable row level security;
alter table public.chat_settings enable row level security;
alter table public.chat_blocks enable row level security;
alter table public.chat_mutes enable row level security;

drop policy if exists chat_conversations_select on public.chat_conversations;
create policy chat_conversations_select on public.chat_conversations
  for select to authenticated using (public.chat_can_read(id));

drop policy if exists chat_members_select on public.chat_members;
create policy chat_members_select on public.chat_members
  for select to authenticated using (public.chat_can_read(conversation_id));

drop policy if exists chat_messages_select on public.chat_messages;
create policy chat_messages_select on public.chat_messages
  for select to authenticated
  using (
    public.chat_can_read(conversation_id)
    or (coalesce(public.is_admin(), false) and exists (select 1 from public.chat_reports r where r.message_id = chat_messages.id))
  );

drop policy if exists chat_messages_insert on public.chat_messages;
create policy chat_messages_insert on public.chat_messages
  for insert to authenticated
  with check (sender_id = auth.uid() and public.chat_can_post(conversation_id));

drop policy if exists chat_message_archive_admin on public.chat_message_archive;
create policy chat_message_archive_admin on public.chat_message_archive
  for select to authenticated using (coalesce(public.is_admin(), false));

drop policy if exists chat_reads_own on public.chat_reads;
create policy chat_reads_own on public.chat_reads
  for select to authenticated using (user_id = auth.uid());

drop policy if exists chat_reports_select on public.chat_reports;
create policy chat_reports_select on public.chat_reports
  for select to authenticated using (reported_by = auth.uid() or coalesce(public.is_admin(), false));

drop policy if exists chat_settings_own on public.chat_settings;
create policy chat_settings_own on public.chat_settings
  for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists chat_blocks_own on public.chat_blocks;
create policy chat_blocks_own on public.chat_blocks
  for all to authenticated using (blocker_id = auth.uid()) with check (blocker_id = auth.uid());

drop policy if exists chat_mutes_select on public.chat_mutes;
create policy chat_mutes_select on public.chat_mutes
  for select to authenticated
  using (user_id = auth.uid() or coalesce(public.is_admin(), false) or public.chat_is_class_teacher(auth.uid(), class_id));

revoke insert, update, delete, truncate on
  public.chat_conversations, public.chat_members, public.chat_message_archive, public.chat_reads,
  public.chat_reports, public.chat_mutes
  from anon, authenticated;
revoke update, delete, truncate on public.chat_messages from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Sending
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.chat_messages_before_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  conv public.chat_conversations%rowtype;
  who record;
begin
  new.sender_id := auth.uid();
  new.created_at := now();
  new.removed_at := null;
  new.removal_kind := null;
  new.body := btrim(new.body);
  if not coalesce(public.chat_can_post(new.conversation_id), false) then
    raise exception 'You can''t post in this conversation';
  end if;
  -- Simple flood protection.
  if (select count(*) from public.chat_messages where sender_id = new.sender_id and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'You are sending messages too quickly. Please wait a moment.';
  end if;
  select * into conv from public.chat_conversations where id = new.conversation_id;
  select * into who from public.chat_identity(new.sender_id, conv.class_id);
  new.sender_name := who.display_name;
  new.sender_label := who.label;
  return new;
end;
$$;

drop trigger if exists chat_messages_before_insert on public.chat_messages;
create trigger chat_messages_before_insert
  before insert on public.chat_messages
  for each row execute function public.chat_messages_before_insert();

create or replace function public.chat_messages_after_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.chat_conversations set last_message_at = new.created_at where id = new.conversation_id;
  insert into public.chat_reads (conversation_id, user_id, last_read_at)
  values (new.conversation_id, new.sender_id, new.created_at)
  on conflict (conversation_id, user_id) do update set last_read_at = excluded.last_read_at;
  return null;
end;
$$;

drop trigger if exists chat_messages_after_insert on public.chat_messages;
create trigger chat_messages_after_insert
  after insert on public.chat_messages
  for each row execute function public.chat_messages_after_insert();

-- ---------------------------------------------------------------------------------------------------------------
-- Functions the app calls
-- ---------------------------------------------------------------------------------------------------------------

-- Makes sure the class spaces exist for every class the signed-in person belongs to.
create or replace function public.chat_ensure_class_spaces()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  my_role text := coalesce(public.chat_role(auth.uid()), 'none');
begin
  if me is null then return; end if;
  insert into public.chat_conversations (kind, class_id)
  select k, c.id
  from public.classes c
  cross join (values ('class_announcements'), ('class_parents')) as kinds(k)
  where c.active
    and (
      my_role = 'admin'
      or (my_role = 'teacher' and c.id in (select public.chat_teacher_class_ids(me)))
      or (my_role = 'parent' and c.id in (select public.chat_parent_class_ids(me)))
    )
  on conflict (kind, class_id) where class_id is not null do nothing;
end;
$$;

create or replace function public.chat_start_direct(p_target uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  k text := public.chat_dm_kind(p_target);
  key text;
  conv uuid;
begin
  if k is null then
    raise exception 'You can''t message this person';
  end if;
  key := least(me::text, p_target::text) || ':' || greatest(me::text, p_target::text);
  select id into conv from public.chat_conversations where direct_key = key;
  if conv is null then
    insert into public.chat_conversations (kind, direct_kind, direct_key, created_by)
    values ('direct', k, key, me)
    returning id into conv;
    insert into public.chat_members (conversation_id, user_id) values (conv, me), (conv, p_target);
  end if;
  return conv;
end;
$$;

create or replace function public.chat_mark_read(p_conversation uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.chat_can_read(p_conversation), false) then return; end if;
  insert into public.chat_reads (conversation_id, user_id, last_read_at)
  values (p_conversation, auth.uid(), now())
  on conflict (conversation_id, user_id) do update set last_read_at = excluded.last_read_at;
end;
$$;

-- Sender only, within 15 minutes. The original is kept in the archive for the school.
create or replace function public.chat_unsend(p_message uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  m public.chat_messages%rowtype;
begin
  select * into m from public.chat_messages where id = p_message for update;
  if not found or m.sender_id is distinct from auth.uid() then
    raise exception 'You can only unsend your own messages';
  end if;
  if m.removed_at is not null then return; end if;
  if m.created_at < now() - interval '15 minutes' then
    raise exception 'Messages can only be unsent within 15 minutes';
  end if;
  insert into public.chat_message_archive (message_id, body, removal_kind, removed_by)
  values (m.id, m.body, 'unsent', auth.uid());
  update public.chat_messages set body = null, removed_at = now(), removal_kind = 'unsent' where id = m.id;
end;
$$;

create or replace function public.chat_report(p_message uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  conv uuid;
begin
  select conversation_id into conv from public.chat_messages where id = p_message;
  if conv is null or not coalesce(public.chat_can_read(conv), false) then
    raise exception 'Message not found';
  end if;
  insert into public.chat_reports (message_id, reported_by, reason)
  values (p_message, auth.uid(), btrim(p_reason))
  on conflict (message_id, reported_by) do update set reason = excluded.reason, status = 'open', created_at = now();
end;
$$;

-- Admins, or the class teacher for messages in their class spaces.
create or replace function public.chat_can_moderate(p_conversation uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or exists (
      select 1 from public.chat_conversations c
      where c.id = p_conversation and c.class_id is not null and public.chat_is_class_teacher(auth.uid(), c.class_id)
    );
$$;

create or replace function public.chat_remove_message(p_message uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  m public.chat_messages%rowtype;
begin
  select * into m from public.chat_messages where id = p_message for update;
  if not found then raise exception 'Message not found'; end if;
  if not (coalesce(public.chat_can_moderate(m.conversation_id), false)
          or (coalesce(public.is_admin(), false) and exists (select 1 from public.chat_reports where message_id = m.id))) then
    raise exception 'Only an admin or the class teacher can remove messages';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Give a reason for removing the message'; end if;
  if m.removed_at is null then
    insert into public.chat_message_archive (message_id, body, removal_kind, removed_by, reason)
    values (m.id, m.body, 'moderated', auth.uid(), btrim(p_reason));
    update public.chat_messages set body = null, removed_at = now(), removal_kind = 'moderated' where id = m.id;
  end if;
  update public.chat_reports
  set status = 'resolved', resolved_by = auth.uid(), resolved_at = now(), resolution_note = btrim(p_reason)
  where message_id = m.id and status = 'open';
end;
$$;

create or replace function public.chat_dismiss_report(p_report uuid, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only an admin can dismiss reports'; end if;
  update public.chat_reports
  set status = 'dismissed', resolved_by = auth.uid(), resolved_at = now(), resolution_note = nullif(btrim(coalesce(p_note, '')), '')
  where id = p_report;
end;
$$;

-- Stops a parent posting in a class parents' chat for a while (admins and the class teacher).
create or replace function public.chat_mute(p_class uuid, p_user uuid, p_days int, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (coalesce(public.is_admin(), false) or public.chat_is_class_teacher(auth.uid(), p_class)) then
    raise exception 'Only an admin or the class teacher can mute members';
  end if;
  if p_days is null or p_days <= 0 then
    delete from public.chat_mutes where class_id = p_class and user_id = p_user;
    return;
  end if;
  insert into public.chat_mutes (class_id, user_id, muted_until, muted_by, reason)
  values (p_class, p_user, now() + make_interval(days => least(p_days, 365)), auth.uid(), nullif(btrim(coalesce(p_reason, '')), ''))
  on conflict (class_id, user_id) do update
    set muted_until = excluded.muted_until, muted_by = excluded.muted_by, reason = excluded.reason;
end;
$$;

-- The signed-in person's conversations with titles, last message and unread counts.
create or replace function public.chat_inbox()
returns table (
  conversation_id uuid,
  kind text,
  direct_kind text,
  class_id uuid,
  class_name text,
  title text,
  subtitle text,
  other_user_id uuid,
  last_message_at timestamptz,
  last_preview text,
  last_sender text,
  unread int,
  can_post boolean
)
language sql
stable
security definer
set search_path = public
as $$
  with me as (select auth.uid() as id, public.chat_role(auth.uid()) as role),
  convs as (
    select c.*
    from public.chat_conversations c, me
    where (
        c.kind = 'direct' and exists (select 1 from public.chat_members m where m.conversation_id = c.id and m.user_id = me.id)
      )
      or (
        c.kind <> 'direct' and (
          (me.role = 'teacher' and c.class_id in (select public.chat_teacher_class_ids(me.id)))
          or (me.role = 'parent' and c.class_id in (select public.chat_parent_class_ids(me.id)))
          or (me.role = 'admin' and c.last_message_at is not null)
        )
      )
  )
  select
    c.id,
    c.kind,
    c.direct_kind,
    c.class_id,
    cl.name,
    case
      when c.kind = 'class_announcements' then cl.name || ' · Announcements'
      when c.kind = 'class_parents' then cl.name || ' · Parents'
      else (select i.display_name from public.chat_identity(o.user_id) i)
    end,
    case
      when c.kind = 'class_announcements' then 'From the teachers'
      when c.kind = 'class_parents' then 'Class parents'' chat'
      else (select i.label from public.chat_identity(o.user_id) i)
    end,
    o.user_id,
    c.last_message_at,
    lm.preview,
    lm.sender_name,
    (
      select count(*)::int from public.chat_messages x
      where x.conversation_id = c.id
        and x.sender_id is distinct from (select id from me)
        and x.created_at > coalesce((select r.last_read_at from public.chat_reads r where r.conversation_id = c.id and r.user_id = (select id from me)), '-infinity')
    ),
    coalesce(public.chat_can_post(c.id), false)
  from convs c
  left join public.classes cl on cl.id = c.class_id
  left join lateral (
    select m.user_id from public.chat_members m where m.conversation_id = c.id and m.user_id <> (select id from me) limit 1
  ) o on true
  left join lateral (
    select case when x.removed_at is null then left(x.body, 120) else 'Message removed' end as preview, x.sender_name
    from public.chat_messages x where x.conversation_id = c.id order by x.created_at desc limit 1
  ) lm on true
  order by c.last_message_at desc nulls last, c.kind;
$$;

-- People the signed-in person can start a private conversation with.
create or replace function public.chat_contacts()
returns table (user_id uuid, display_name text, label text, kind text, class_names text)
language sql
stable
security definer
set search_path = public
as $$
  with me as (select auth.uid() as id, public.chat_role(auth.uid()) as role),
  candidates as (
    -- Parents of pupils in classes I teach (teachers) or in any class (admins), and parents in my children's classes.
    select distinct gul.user_id, s.class_id
    from public.guardian_user_links gul
    join public.student_guardians sg on sg.guardian_id = gul.guardian_id
    join public.students s on s.id = sg.student_id, me
    where s.class_id is not null and s.status in ('enrolled', 'active')
      and (
        me.role = 'admin'
        or (me.role = 'teacher' and s.class_id in (select public.chat_teacher_class_ids(me.id)))
        or (me.role = 'parent' and s.class_id in (select public.chat_parent_class_ids(me.id)))
      )
    union
    -- Teachers of my children's classes.
    select t.teacher_id, t.class_id
    from (
      select teacher_id, class_id from public.teacher_class_assignments where active
      union
      select teacher_id, class_id from public.teacher_subject_assignments where active
    ) t, me
    where me.role = 'parent' and t.class_id in (select public.chat_parent_class_ids(me.id))
  )
  select
    c.user_id,
    (select i.display_name from public.chat_identity(c.user_id) i),
    (select i.label from public.chat_identity(c.user_id) i),
    public.chat_dm_kind(c.user_id),
    string_agg(distinct cl.name, ', ')
  from candidates c
  join public.classes cl on cl.id = c.class_id
  where c.user_id <> (select id from me) and public.chat_dm_kind(c.user_id) is not null
  group by c.user_id
  order by 4, 2;
$$;

-- When does this teacher usually reply? (Shown to parents.)
create or replace function public.chat_reply_hours(p_user uuid)
returns table (reply_from time, reply_to time, weekdays_only boolean)
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(s.reply_from, '08:00'), coalesce(s.reply_to, '16:00'), coalesce(s.reply_weekdays_only, true)
  from (select 1) one
  left join public.chat_settings s on s.user_id = p_user
  where public.chat_role(p_user) in ('teacher', 'admin');
$$;

-- For "Seen" under your last direct message: when the other person last read the conversation.
create or replace function public.chat_other_read_at(p_conversation uuid)
returns timestamptz
language sql
stable
security definer
set search_path = public
as $$
  select r.last_read_at
  from public.chat_conversations c
  join public.chat_members m on m.conversation_id = c.id and m.user_id <> auth.uid()
  left join public.chat_reads r on r.conversation_id = c.id and r.user_id = m.user_id
  where c.id = p_conversation and c.kind = 'direct'
    and exists (select 1 from public.chat_members me where me.conversation_id = c.id and me.user_id = auth.uid())
  limit 1;
$$;

-- Unread messages across all conversations (the badge on "Messages").
create or replace function public.chat_unread_total()
returns int
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(sum(unread), 0)::int from public.chat_inbox();
$$;

-- Names of the people in a conversation (for admins looking over teacher-parent messages).
create or replace function public.chat_conversation_people(p_conversation uuid)
returns table (user_id uuid, display_name text, label text)
language sql
stable
security definer
set search_path = public
as $$
  select m.user_id, i.display_name, i.label
  from public.chat_members m
  cross join lateral public.chat_identity(m.user_id) i
  where m.conversation_id = p_conversation and coalesce(public.chat_can_read(p_conversation), false);
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'chat_parent_class_ids(uuid)', 'chat_teacher_class_ids(uuid)', 'chat_role(uuid)', 'chat_is_class_teacher(uuid, uuid)',
    'chat_identity(uuid, uuid)', 'chat_can_read(uuid)', 'chat_dm_kind(uuid)', 'chat_can_post(uuid)',
    'chat_ensure_class_spaces()', 'chat_start_direct(uuid)', 'chat_mark_read(uuid)', 'chat_unsend(uuid)',
    'chat_report(uuid, text)', 'chat_can_moderate(uuid)', 'chat_remove_message(uuid, text)', 'chat_dismiss_report(uuid, text)',
    'chat_mute(uuid, uuid, int, text)', 'chat_inbox()', 'chat_contacts()', 'chat_reply_hours(uuid)',
    'chat_other_read_at(uuid)', 'chat_unread_total()', 'chat_conversation_people(uuid)'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end;
$$;

-- Result management (see docs/migrations/20261026_result_management.sql)

alter table public.grading_scales add column if not exists remark text;

insert into public.grading_scales (level, grade, min_score, max_score, remark, active)
select lvl, g.grade, g.min_score, g.max_score, g.remark, true
from unnest(array['creche', 'primary', 'secondary']::public.school_level[]) as lvl
cross join (
  values
    ('A', 80::numeric, 100::numeric, 'Excellent'),
    ('B', 70, 79.99, 'Very Good'),
    ('C', 60, 69.99, 'Good'),
    ('D', 50, 59.99, 'Pass'),
    ('F', 0, 49.99, 'Fail')
) as g(grade, min_score, max_score, remark)
on conflict (level, grade) do update
  set min_score = excluded.min_score,
      max_score = excluded.max_score,
      remark = excluded.remark,
      active = true,
      updated_at = now();

update public.grading_scales
set active = false, updated_at = now()
where grade not in ('A', 'B', 'C', 'D', 'F') and active;

-- Creates the sheet's columns if it has none yet. p_columns: [{"label": "1st CA", "group": "ca", "max": 20}, ...]
-- Returns how many columns were created (0 if the sheet already had columns or is locked).
create or replace function public.ensure_result_sheet(p_class uuid, p_subject uuid, p_term uuid, p_columns jsonb)
returns int
language plpgsql
security invoker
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

revoke all on function public.ensure_result_sheet(uuid, uuid, uuid, jsonb) from public, anon;
grant execute on function public.ensure_result_sheet(uuid, uuid, uuid, jsonb) to authenticated;

-- Fix the results permission loop (see docs/migrations/20261028_fix_results_policy_loop.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Fix the results permission loop (academic_assessments <-> academic_assessment_scores)
-- ---------------------------------------------------------------------------------------------------------------

-- Staff other than teachers (admins, front desk, nurse) work on every sheet; teachers only on subjects they teach.
create or replace function public.can_manage_results(p_class uuid, p_subject uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() is distinct from 'teacher')
    or (public.current_role() = 'teacher' and coalesce(public.teacher_teaches(p_class, p_subject), false));
$$;

-- Same check for one result column, looked up without going through academic_assessments' own rules.
create or replace function public.can_manage_assessment(p_assessment uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select public.can_manage_results(a.class_id, a.subject_id) from public.academic_assessments a where a.id = p_assessment),
    false
  );
$$;

-- A parent or pupil may see a result column when their own child (or they themselves) has a score in it.
create or replace function public.portal_can_see_assessment(p_assessment uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.academic_assessment_scores s
    where s.assessment_id = p_assessment
      and (
        exists (
          select 1
          from public.guardian_user_links gul
          join public.student_guardians sg on sg.guardian_id = gul.guardian_id
          where gul.user_id = auth.uid() and sg.student_id = s.student_id
        )
        or exists (
          select 1 from public.student_user_links sul
          where sul.user_id = auth.uid() and sul.student_id = s.student_id
        )
      )
  );
$$;

revoke all on function public.can_manage_results(uuid, uuid) from public, anon;
revoke all on function public.can_manage_assessment(uuid) from public, anon;
revoke all on function public.portal_can_see_assessment(uuid) from public, anon;
-- Policies run as the signed-in user, so the user needs execute on the helpers they call.
grant execute on function public.can_manage_results(uuid, uuid) to authenticated;
grant execute on function public.can_manage_assessment(uuid) to authenticated;
grant execute on function public.portal_can_see_assessment(uuid) to authenticated;

drop policy if exists academic_assessments_staff_all on public.academic_assessments;
create policy academic_assessments_staff_all
  on public.academic_assessments
  for all
  to authenticated
  using (public.can_manage_results(class_id, subject_id))
  with check (public.can_manage_results(class_id, subject_id));

drop policy if exists academic_assessments_parent_student_select on public.academic_assessments;
create policy academic_assessments_parent_student_select
  on public.academic_assessments
  for select
  to authenticated
  using (public.portal_can_see_assessment(id));

drop policy if exists academic_assessment_scores_staff_all on public.academic_assessment_scores;
create policy academic_assessment_scores_staff_all
  on public.academic_assessment_scores
  for all
  to authenticated
  using (public.can_manage_assessment(assessment_id))
  with check (public.can_manage_assessment(assessment_id));

-- Close the parent/pupil access gap (see docs/migrations/20261028_close_parent_access_gap.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Close the parent/pupil access gap on classes, students and attendance
-- ---------------------------------------------------------------------------------------------------------------

-- Admins and non-teaching staff (front desk, nurse) work on every class; teachers only on their own classes.
-- Parents, pupils and unknown roles get a definite false.
create or replace function public.staff_can_class(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() is distinct from 'teacher')
    or (public.current_role() = 'teacher' and coalesce(public.teacher_has_class(p_class), false));
$$;

revoke all on function public.staff_can_class(uuid) from public, anon;
-- Policies run as the signed-in user, so the user needs execute on it.
grant execute on function public.staff_can_class(uuid) to authenticated;

drop policy if exists classes_staff_all on public.classes;
create policy classes_staff_all
  on public.classes
  for all
  to authenticated
  using (public.staff_can_class(id))
  with check (public.staff_can_class(id));

-- Parents, pupils and exam conductors read class names. Staff are covered above, and teachers keep seeing only
-- their own classes so their class lists don't change.
drop policy if exists classes_portal_select on public.classes;
create policy classes_portal_select
  on public.classes
  for select
  to authenticated
  using (not coalesce(public.is_staff(), false));

drop policy if exists students_staff_all on public.students;
create policy students_staff_all
  on public.students
  for all
  to authenticated
  using (public.staff_can_class(class_id))
  with check (public.staff_can_class(class_id));

drop policy if exists student_attendance_staff_all on public.student_attendance;
create policy student_attendance_staff_all
  on public.student_attendance
  for all
  to authenticated
  using (public.staff_can_class(class_id))
  with check (public.staff_can_class(class_id));

-- ===== From migrations/20261101_payment_ids_bank_inbox.sql =====
-- Payment IDs and the bank inbox
--
-- Parents pay by bank transfer and put two things in the transfer description:
--     <the child's admission number>  <a payment ID>        e.g.  GRE/2026/447 SF
-- The payment ID says what the money is for. It is either
--   - the short code of a fee type ("SF" = School fees, "UNI" = Uniform ...), set on each revenue category, or
--   - an invoice number (INV-2026-00012), which points at one exact invoice.
-- When the bank statement (CSV) or a bank email alert comes in, the app reads the admission number and the
-- payment ID from the description and lines the payment up with the child's invoice.
--
-- 1. revenue_categories.payment_code: the short fee-type code (unique, 2-8 letters/digits). Existing categories
--    get a code now (initials, e.g. "School fees" -> SF); admins can change them in Finance > Fees > Revenue categories.
-- 2. finance_bank_lines: the inbox. Every credit found on a statement or alert lands here once (a fingerprint
--    stops the same line being added twice), with who/what the app thinks it is for. Admins review it.
-- 3. record_bank_line(line, invoice, student): turns an inbox line into a posted payment and allocates it to the
--    invoice, in one step. Only admins can call it. record_bank_line_unchecked is for the email-alert endpoint,
--    which runs with the service key.
-- Run AFTER 20261019_teacher_subject_assignments.sql. Safe to run twice.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Payment codes
-- ---------------------------------------------------------------------------------------------------------------

alter table public.revenue_categories add column if not exists payment_code text;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'revenue_categories_payment_code_format'
  ) then
    alter table public.revenue_categories
      add constraint revenue_categories_payment_code_format check (payment_code is null or payment_code ~ '^[A-Z0-9]{2,8}$');
  end if;
end;
$$;

create unique index if not exists revenue_categories_payment_code_uidx on public.revenue_categories (payment_code);

-- Give every category without a code one: initials of its words (School fees -> SF), or the first three letters
-- of a single word (Uniform -> UNI). Numbers are added when the code is taken or reserved.
do $$
declare
  c record;
  base text;
  candidate text;
  n int;
begin
  for c in select id, name from public.revenue_categories where payment_code is null order by created_at, name loop
    select coalesce(string_agg(upper(left(w, 1)), ''), '')
      into base
      from regexp_split_to_table(regexp_replace(c.name, '[^A-Za-z0-9 ]', ' ', 'g'), '\s+') as w
      where w <> '';
    if length(base) < 2 then
      base := upper(left(regexp_replace(c.name, '[^A-Za-z0-9]', '', 'g'), 3));
    end if;
    if length(base) < 2 then
      base := 'FEE';
    end if;
    base := left(base, 6);

    candidate := base;
    n := 1;
    while candidate in ('INV', 'NGN', 'GRE', 'POS', 'TRF', 'NIP')
      or exists (select 1 from public.revenue_categories x where x.payment_code = candidate) loop
      n := n + 1;
      candidate := base || n::text;
    end loop;

    update public.revenue_categories set payment_code = candidate where id = c.id;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. The bank inbox
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.finance_bank_lines (
  id uuid primary key default gen_random_uuid(),
  -- date + amount + description + bank reference, so the same line is never added twice
  fingerprint text not null unique,
  source text not null default 'statement' check (source in ('statement', 'email', 'manual')),
  txn_date date,
  amount numeric(12,2) not null check (amount > 0),
  narration text not null,
  bank_reference text,
  status text not null default 'pending' check (status in ('pending', 'recorded', 'ignored')),
  -- what the app worked out from the description
  match_student_id uuid references public.students(id) on delete set null,
  match_invoice_id uuid references public.finance_invoices(id) on delete set null,
  match_category_id uuid references public.revenue_categories(id) on delete set null,
  -- auto = sure enough to record without a person; review = needs a look; none = nothing recognised
  match_level text not null default 'none' check (match_level in ('auto', 'review', 'none')),
  match_note text,
  payment_transaction_id uuid references public.finance_payment_transactions(id) on delete set null,
  recorded_by uuid references auth.users(id) on delete set null,
  recorded_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists finance_bank_lines_status_idx on public.finance_bank_lines (status, created_at desc);

drop trigger if exists finance_bank_lines_set_updated_at on public.finance_bank_lines;
create trigger finance_bank_lines_set_updated_at
  before update on public.finance_bank_lines
  for each row execute procedure public.set_updated_at();

alter table public.finance_bank_lines enable row level security;

-- Money records: admins only.
drop policy if exists finance_bank_lines_admin_all on public.finance_bank_lines;
create policy finance_bank_lines_admin_all
  on public.finance_bank_lines
  for all
  to authenticated
  using (coalesce(public.is_admin(), false))
  with check (coalesce(public.is_admin(), false));

revoke all on public.finance_bank_lines from anon;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Recording an inbox line as a payment
-- ---------------------------------------------------------------------------------------------------------------

-- Does the work without a permission check. Not callable through the API by signed-in users.
create or replace function public.record_bank_line_unchecked(p_line uuid, p_invoice uuid, p_student uuid, p_by uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  l record;
  inv record;
  v_student uuid := p_student;
  v_guardian uuid;
  v_year uuid;
  v_term uuid;
  v_balance numeric := 0;
  v_alloc numeric := 0;
  v_txn uuid;
begin
  select * into l from public.finance_bank_lines where id = p_line for update;
  if not found then
    raise exception 'That bank line no longer exists';
  end if;
  if l.status <> 'pending' then
    raise exception 'That bank line was already recorded or ignored';
  end if;

  if p_invoice is not null then
    select i.student_id, i.bill_to_guardian_id, i.academic_year_id, i.academic_term_id, i.status
      into inv
      from public.finance_invoices i
      where i.id = p_invoice;
    if not found then
      raise exception 'That invoice no longer exists';
    end if;
    if inv.status = 'void' then
      raise exception 'That invoice is void';
    end if;
    v_student := coalesce(v_student, inv.student_id);
    v_guardian := inv.bill_to_guardian_id;
    v_year := inv.academic_year_id;
    v_term := inv.academic_term_id;
    select coalesce(b.balance, 0) into v_balance from public.finance_invoice_balances b where b.invoice_id = p_invoice;
  end if;

  if v_student is null and p_invoice is null then
    raise exception 'Choose the student or invoice this payment is for';
  end if;

  if v_guardian is null and v_student is not null then
    select sg.guardian_id into v_guardian
      from public.student_guardians sg
      where sg.student_id = v_student
      order by sg.is_primary desc
      limit 1;
  end if;

  insert into public.finance_payment_transactions (
    direction, guardian_id, student_id, academic_year_id, academic_term_id, amount, currency,
    provider, provider_txn_id, method, reference, notes, paid_at, status, received_by
  )
  values (
    'inflow', v_guardian, v_student, v_year, v_term, l.amount, 'NGN',
    'bank', l.fingerprint, 'transfer',
    coalesce(nullif(l.bank_reference, ''), left(l.narration, 120)),
    'From the bank ' || l.source || ': ' || l.narration,
    case when l.txn_date is null then now() else (l.txn_date::text || ' 12:00:00+01')::timestamptz end,
    'posted', p_by
  )
  returning id into v_txn;

  if p_invoice is not null and v_balance > 0 then
    v_alloc := least(l.amount, v_balance);
    insert into public.finance_payment_allocations (payment_transaction_id, invoice_id, amount)
    values (v_txn, p_invoice, v_alloc);
  end if;

  update public.finance_bank_lines
     set status = 'recorded',
         match_student_id = v_student,
         match_invoice_id = p_invoice,
         payment_transaction_id = v_txn,
         recorded_by = p_by,
         recorded_at = now()
   where id = p_line;

  return jsonb_build_object('payment_id', v_txn, 'allocated', v_alloc, 'on_account', l.amount - v_alloc);
end;
$$;

revoke all on function public.record_bank_line_unchecked(uuid, uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.record_bank_line_unchecked(uuid, uuid, uuid, uuid) to service_role;

create or replace function public.record_bank_line(p_line uuid, p_invoice uuid default null, p_student uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can record payments';
  end if;
  return public.record_bank_line_unchecked(p_line, p_invoice, p_student, auth.uid());
end;
$$;

revoke all on function public.record_bank_line(uuid, uuid, uuid) from public, anon;
grant execute on function public.record_bank_line(uuid, uuid, uuid) to authenticated;


-- Weekly welfare scores (see docs/migrations/20261102_weekly_welfare.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- 1-2. Week column and one rating per pupil, criterion and week
-- ---------------------------------------------------------------------------------------------------------------

alter table public.welfare_ratings add column if not exists week_start date;

do $$
declare
  c record;
begin
  -- The old one-per-term unique constraint (its name depends on how the table was created).
  for c in
    select con.conname
    from pg_constraint con
    where con.conrelid = 'public.welfare_ratings'::regclass
      and con.contype = 'u'
      and (
        select array_agg(att.attname::text order by att.attname)
        from unnest(con.conkey) k
        join pg_attribute att on att.attrelid = con.conrelid and att.attnum = k
      ) = array['academic_term_id', 'criterion_id', 'student_id']
  loop
    execute format('alter table public.welfare_ratings drop constraint %I', c.conname);
  end loop;
end;
$$;

create unique index if not exists welfare_ratings_week_key
  on public.welfare_ratings (student_id, academic_term_id, criterion_id, week_start) nulls not distinct;

create index if not exists welfare_ratings_class_week_idx on public.welfare_ratings (class_id, academic_term_id, week_start);

do $$
begin
  alter table public.welfare_ratings
    add constraint welfare_ratings_week_is_monday check (week_start is null or extract(isodow from week_start) = 1);
exception
  when duplicate_object then null;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Lock and history trigger
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.welfare_ratings_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.welfare_ratings%rowtype := case when tg_op = 'DELETE' then old else new end;
  label text;
begin
  if not public.result_lock_bypassed() and (
    public.result_term_published(r.class_id, r.academic_term_id)
    or (tg_op = 'UPDATE' and public.result_term_published(old.class_id, old.academic_term_id))
  ) then
    raise exception 'These report cards are published, so welfare ratings are locked. An admin must unpublish them (giving a reason) first.';
  end if;
  if tg_op = 'UPDATE' and new.rating is not distinct from old.rating then
    return new;
  end if;
  -- An upsert of an existing rating fires this insert trigger first, then becomes an update (recorded then).
  if tg_op = 'INSERT' and exists (
    select 1 from public.welfare_ratings x
    where x.student_id = new.student_id
      and x.academic_term_id = new.academic_term_id
      and x.criterion_id = new.criterion_id
      and x.week_start is not distinct from new.week_start
  ) then
    return new;
  end if;
  select name into label from public.welfare_criteria where id = r.criterion_id;
  label := coalesce(label, 'Welfare');
  if r.week_start is not null then
    label := label || ' · week of ' || to_char(r.week_start, 'FMDD Mon YYYY');
  end if;
  perform public.log_result_event(
    case tg_op when 'INSERT' then 'rating_added' when 'UPDATE' then 'rating_changed' else 'rating_deleted' end,
    r.class_id, null, r.academic_term_id, null, r.student_id, r.criterion_id, label,
    case when tg_op = 'INSERT' then null else old.rating end,
    case when tg_op = 'DELETE' then null else new.rating end
  );
  return r;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. The school's criteria and marks, for every level
-- ---------------------------------------------------------------------------------------------------------------

-- One block, no helper table: the list is read from JSON in each statement. (A temporary table here made the
-- Supabase SQL editor offer "enable Row Level Security", which added a statement that failed after the table was gone.)
do $$
declare
  wanted constant jsonb := $json$[
    {"name": "Attendance", "description": "Days present out of the days attendance was taken that week.", "source": "attendance", "max_points": 15, "position": 1},
    {"name": "Punctuality", "description": "Days on time out of the days present that week (from \"late\" attendance marks).", "source": "punctuality", "max_points": 10, "position": 2},
    {"name": "Uniform & appearance", "description": "Uniform checks passed out of the checks done that week.", "source": "uniform", "max_points": 10, "position": 3},
    {"name": "Conduct", "description": "Starts full each week; discipline records that week take points off by severity.", "source": "conduct", "max_points": 15, "position": 4},
    {"name": "Politeness & respect", "description": "Greets, listens and speaks respectfully to staff and pupils.", "source": "rating", "max_points": 10, "position": 5},
    {"name": "Honesty", "description": "Tells the truth and owns up to mistakes.", "source": "rating", "max_points": 5, "position": 6},
    {"name": "Cooperation & relationship with others", "description": "Works and plays well with others; kind and helpful.", "source": "rating", "max_points": 5, "position": 7},
    {"name": "Attentiveness & self-control", "description": "Pays attention in class and manages own behaviour.", "source": "rating", "max_points": 5, "position": 8},
    {"name": "Leadership & responsibility", "description": "Takes on duties, keeps promises, leads by example.", "source": "rating", "max_points": 5, "position": 9},
    {"name": "Participation (sports, clubs, crafts)", "description": "Takes part in sports, clubs, crafts and school activities.", "source": "rating", "max_points": 20, "position": 10}
  ]$json$;
begin
  update public.welfare_criteria c
  set max_points = w.max_points,
      position = w.position,
      active = true,
      description = case when c.source = w.source then w.description else c.description end,
      updated_at = now()
  from jsonb_to_recordset(wanted) as w(name text, description text, source text, max_points numeric, position int)
  where c.name = w.name
    and (c.max_points is distinct from w.max_points or c.position is distinct from w.position or not c.active
         or (c.source = w.source and c.description is distinct from w.description));

  insert into public.welfare_criteria (level, name, description, source, max_points, position)
  select lvl, w.name, w.description, w.source, w.max_points, w.position
  from unnest(array['creche', 'primary', 'secondary']::public.school_level[]) as lvl
  cross join jsonb_to_recordset(wanted) as w(name text, description text, source text, max_points numeric, position int)
  on conflict (level, name) do nothing;

  update public.welfare_criteria c
  set active = false, updated_at = now()
  where c.active
    and not exists (select 1 from jsonb_to_recordset(wanted) as w(name text) where w.name = c.name);
end;
$$;


-- ===== From migrations/20261103_staff_signatures.sql =====
-- Staff signatures for certificates (3 Nov 2026). Run AFTER 20261102_weekly_welfare.sql.
--
-- 1. staff_signatures: each member of staff draws (or uploads) their signature once on their profile page. It is
--    kept as a small PNG picture with the name to print under it. Only that person can add, change or remove it;
--    other staff can see it (a class teacher prints certificates signed by the head teacher). Parents only ever see it
--    printed on their child's certificate.
-- 2. school_settings: one row for the whole school. head_teacher_id = whose signature goes on the "Head teacher" line
--    of every certificate, and head_teacher_title = the words under it ("Head teacher", "Principal" ...). Only admins
--    can change it (Admin → Settings).
--
-- Safe to run twice. The Supabase editor may warn about "destructive operations": that is the policies below being
-- replaced (drop policy if exists). Nothing is deleted. Both tables have Row Level Security on.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Signatures
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.staff_signatures (
  user_id uuid primary key references auth.users(id) on delete cascade,
  signature text not null,
  signed_name text not null,
  updated_at timestamptz not null default now(),
  constraint staff_signatures_png check (signature like 'data:image/png;base64,%' and length(signature) <= 400000),
  constraint staff_signatures_name check (length(btrim(signed_name)) between 2 and 80)
);

alter table public.staff_signatures enable row level security;

drop policy if exists staff_signatures_staff_select on public.staff_signatures;
create policy staff_signatures_staff_select
  on public.staff_signatures
  for select
  to authenticated
  using (coalesce(public.is_staff(), false));

drop policy if exists staff_signatures_own_insert on public.staff_signatures;
create policy staff_signatures_own_insert
  on public.staff_signatures
  for insert
  to authenticated
  with check (user_id = auth.uid() and coalesce(public.is_staff(), false));

drop policy if exists staff_signatures_own_update on public.staff_signatures;
create policy staff_signatures_own_update
  on public.staff_signatures
  for update
  to authenticated
  using (user_id = auth.uid() and coalesce(public.is_staff(), false))
  with check (user_id = auth.uid() and coalesce(public.is_staff(), false));

drop policy if exists staff_signatures_own_delete on public.staff_signatures;
create policy staff_signatures_own_delete
  on public.staff_signatures
  for delete
  to authenticated
  using (user_id = auth.uid() and coalesce(public.is_staff(), false));

-- ---------------------------------------------------------------------------------------------------------------
-- 2. School settings (one row)
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.school_settings (
  id boolean primary key default true,
  head_teacher_id uuid references auth.users(id) on delete set null,
  head_teacher_title text not null default 'Head teacher',
  updated_at timestamptz not null default now(),
  constraint school_settings_one_row check (id),
  constraint school_settings_title check (length(btrim(head_teacher_title)) between 2 and 40)
);

insert into public.school_settings (id) values (true) on conflict (id) do nothing;

alter table public.school_settings enable row level security;

drop policy if exists school_settings_staff_select on public.school_settings;
create policy school_settings_staff_select
  on public.school_settings
  for select
  to authenticated
  using (coalesce(public.is_staff(), false));

drop policy if exists school_settings_admin_update on public.school_settings;
create policy school_settings_admin_update
  on public.school_settings
  for update
  to authenticated
  using (coalesce(public.is_admin(), false))
  with check (coalesce(public.is_admin(), false));

-- Compulsory welfare weeks (see docs/migrations/20261104_welfare_compulsory_weeks.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Compulsory welfare weeks
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.welfare_compulsory_weeks (
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  week_start date not null,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  primary key (academic_term_id, week_start),
  constraint welfare_compulsory_weeks_monday check (extract(isodow from week_start) = 1)
);

alter table public.welfare_compulsory_weeks enable row level security;

drop policy if exists welfare_compulsory_weeks_staff_select on public.welfare_compulsory_weeks;
create policy welfare_compulsory_weeks_staff_select
  on public.welfare_compulsory_weeks
  for select
  to authenticated
  using (coalesce(public.is_staff(), false));

-- Changes go through the function below only.
revoke insert, update, delete on public.welfare_compulsory_weeks from anon, authenticated;

-- Replaces the compulsory weeks of a term with p_weeks (Mondays). An empty list means nothing is compulsory.
create or replace function public.set_welfare_compulsory_weeks(p_term uuid, p_weeks date[])
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  saved integer;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can choose the compulsory welfare weeks';
  end if;
  if p_term is null or not exists (select 1 from public.academic_terms where id = p_term) then
    raise exception 'Term not found';
  end if;
  if exists (select 1 from unnest(coalesce(p_weeks, '{}'::date[])) as w(d) where extract(isodow from w.d) <> 1) then
    raise exception 'Each week must start on a Monday';
  end if;

  delete from public.welfare_compulsory_weeks where academic_term_id = p_term;
  insert into public.welfare_compulsory_weeks (academic_term_id, week_start)
  select distinct p_term, w.d from unnest(coalesce(p_weeks, '{}'::date[])) as w(d)
  on conflict do nothing;
  get diagnostics saved = row_count;
  return saved;
end;
$$;

revoke all on function public.set_welfare_compulsory_weeks(uuid, date[]) from public, anon;
grant execute on function public.set_welfare_compulsory_weeks(uuid, date[]) to authenticated;

-- Assignments and classwork (see docs/migrations/20261105_assignments.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- 1. Assignments
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.assignments (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid references public.subjects(id) on delete cascade,
  academic_term_id uuid references public.academic_terms(id) on delete set null,
  kind text not null default 'assignment' check (kind in ('assignment', 'classwork')),
  title text not null check (length(btrim(title)) between 2 and 160),
  instructions text check (instructions is null or length(instructions) <= 20000),
  attachment_path text,
  attachment_name text,
  due_at timestamptz,
  max_score numeric(6,2) check (max_score is null or max_score > 0),
  accepts_late boolean not null default true,
  result_assessment_id uuid references public.academic_assessments(id) on delete set null,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists assignments_class_idx on public.assignments (class_id, due_at desc);

alter table public.assignments enable row level security;

-- A parent or pupil linked to a pupil in this class (pupils who have left don't count).
create or replace function public.portal_sees_class(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.students s
    where s.class_id = p_class
      and s.status not in ('withdrawn', 'graduated', 'transferred')
      and (
        exists (select 1 from public.student_user_links sul where sul.user_id = auth.uid() and sul.student_id = s.id)
        or exists (
          select 1
          from public.guardian_user_links gul
          join public.student_guardians sg on sg.guardian_id = gul.guardian_id
          where gul.user_id = auth.uid() and sg.student_id = s.id
        )
      )
  );
$$;

-- The pupil (themselves) or their parent.
create or replace function public.portal_sees_student(p_student uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.student_user_links sul where sul.user_id = auth.uid() and sul.student_id = p_student)
    or exists (
      select 1
      from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid() and sg.student_id = p_student
    );
$$;

create or replace function public.can_manage_assignment(p_assignment uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select public.can_manage_results(a.class_id, a.subject_id) from public.assignments a where a.id = p_assignment),
    false
  );
$$;

revoke all on function public.portal_sees_class(uuid) from public, anon;
revoke all on function public.portal_sees_student(uuid) from public, anon;
revoke all on function public.can_manage_assignment(uuid) from public, anon;
grant execute on function public.portal_sees_class(uuid) to authenticated;
grant execute on function public.portal_sees_student(uuid) to authenticated;
grant execute on function public.can_manage_assignment(uuid) to authenticated;

drop policy if exists assignments_staff_all on public.assignments;
create policy assignments_staff_all
  on public.assignments
  for all
  to authenticated
  using (public.can_manage_results(class_id, subject_id))
  with check (public.can_manage_results(class_id, subject_id));

drop policy if exists assignments_portal_select on public.assignments;
create policy assignments_portal_select
  on public.assignments
  for select
  to authenticated
  using (public.portal_sees_class(class_id));

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Submissions
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.assignment_submissions (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.assignments(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  body text check (body is null or length(body) <= 20000),
  file_path text,
  file_name text,
  file_type text,
  submitted_at timestamptz,
  submitted_by uuid references auth.users(id) on delete set null,
  score numeric(6,2) check (score is null or score >= 0),
  feedback text check (feedback is null or length(feedback) <= 4000),
  marked_at timestamptz,
  marked_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (assignment_id, student_id)
);

create index if not exists assignment_submissions_student_idx on public.assignment_submissions (student_id);

alter table public.assignment_submissions enable row level security;

drop policy if exists assignment_submissions_staff_select on public.assignment_submissions;
create policy assignment_submissions_staff_select
  on public.assignment_submissions
  for select
  to authenticated
  using (public.can_manage_assignment(assignment_id));

drop policy if exists assignment_submissions_portal_select on public.assignment_submissions;
create policy assignment_submissions_portal_select
  on public.assignment_submissions
  for select
  to authenticated
  using (public.portal_sees_student(student_id));

-- Writes only through the two functions below.
revoke insert, update, delete on public.assignment_submissions from anon, authenticated;

-- A pupil hands in (or changes) their work. Text, a file, or both.
create or replace function public.submit_assignment(p_assignment uuid, p_body text, p_file_path text, p_file_name text, p_file_type text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.assignments%rowtype;
  me uuid;
  existing public.assignment_submissions%rowtype;
  body text := nullif(btrim(coalesce(p_body, '')), '');
  saved uuid;
begin
  select sul.student_id into me from public.student_user_links sul where sul.user_id = auth.uid();
  if me is null then
    raise exception 'Only pupils can hand in work';
  end if;
  select * into a from public.assignments where id = p_assignment;
  if a.id is null then
    raise exception 'Assignment not found';
  end if;
  if not exists (select 1 from public.students s where s.id = me and s.class_id = a.class_id) then
    raise exception 'This assignment is for another class';
  end if;
  select * into existing from public.assignment_submissions where assignment_id = p_assignment and student_id = me;
  if existing.marked_at is not null then
    raise exception 'Your teacher has already marked this work, so it can''t be changed';
  end if;
  if a.due_at is not null and now() > a.due_at and not a.accepts_late then
    raise exception 'The due date has passed and this teacher isn''t accepting late work';
  end if;
  if p_file_path is not null and p_file_path not like 'work/' || p_assignment::text || '/' || me::text || '/%' then
    raise exception 'That file belongs to someone else';
  end if;
  if body is null and p_file_path is null then
    raise exception 'Write an answer or add a photo or file of your work';
  end if;

  insert into public.assignment_submissions as s (assignment_id, student_id, body, file_path, file_name, file_type, submitted_at, submitted_by, updated_at)
  values (p_assignment, me, body, p_file_path, nullif(btrim(coalesce(p_file_name, '')), ''), p_file_type, now(), auth.uid(), now())
  on conflict (assignment_id, student_id) do update
    set body = excluded.body,
        file_path = excluded.file_path,
        file_name = excluded.file_name,
        file_type = excluded.file_type,
        submitted_at = now(),
        submitted_by = auth.uid(),
        updated_at = now()
  returning s.id into saved;
  return saved;
end;
$$;

-- A teacher marks a pupil's work (also work handed in on paper, which has no submission yet). Null score and
-- feedback clears the mark.
create or replace function public.mark_submission(p_assignment uuid, p_student uuid, p_score numeric, p_feedback text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.assignments%rowtype;
  feedback text := nullif(btrim(coalesce(p_feedback, '')), '');
  clearing boolean := p_score is null and nullif(btrim(coalesce(p_feedback, '')), '') is null;
  saved uuid;
begin
  if not coalesce(public.can_manage_assignment(p_assignment), false) then
    raise exception 'Only the teacher of this class and subject (or an admin) can mark this work';
  end if;
  select * into a from public.assignments where id = p_assignment;
  if not exists (select 1 from public.students s where s.id = p_student and s.class_id = a.class_id) then
    raise exception 'That pupil isn''t in this class';
  end if;
  if p_score is not null and (p_score < 0 or (a.max_score is not null and p_score > a.max_score)) then
    raise exception 'The mark must be between 0 and %', coalesce(a.max_score::float8::text, 'the total');
  end if;

  insert into public.assignment_submissions as s (assignment_id, student_id, score, feedback, marked_at, marked_by, updated_at)
  values (p_assignment, p_student, p_score, feedback, case when clearing then null else now() end, case when clearing then null else auth.uid() end, now())
  on conflict (assignment_id, student_id) do update
    set score = excluded.score,
        feedback = excluded.feedback,
        marked_at = excluded.marked_at,
        marked_by = excluded.marked_by,
        updated_at = now()
  returning s.id into saved;
  return saved;
end;
$$;

revoke all on function public.submit_assignment(uuid, text, text, text, text) from public, anon;
revoke all on function public.mark_submission(uuid, uuid, numeric, text) from public, anon;
grant execute on function public.submit_assignment(uuid, text, text, text, text) to authenticated;
grant execute on function public.mark_submission(uuid, uuid, numeric, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Files (private bucket)
-- ---------------------------------------------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'assignment-files',
  'assignment-files',
  false,
  10485760,
  array[
    'image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf',
    'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'text/plain'
  ]
)
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Who may read (p_write = false) or write (p_write = true) a file at this path in the assignment-files bucket.
create or replace function public.assignment_file_allowed(p_name text, p_write boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  parts text[] := string_to_array(p_name, '/');
  uuid_re constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  a public.assignments%rowtype;
  pupil uuid;
begin
  if coalesce(array_length(parts, 1), 0) < 3 or parts[2] !~ uuid_re then
    return false;
  end if;
  select * into a from public.assignments where id = parts[2]::uuid;
  if a.id is null then
    return false;
  end if;
  if parts[1] = 'briefs' then
    return coalesce(public.can_manage_results(a.class_id, a.subject_id), false)
      or (not p_write and coalesce(public.portal_sees_class(a.class_id), false));
  end if;
  if parts[1] = 'work' then
    if coalesce(array_length(parts, 1), 0) < 4 or parts[3] !~ uuid_re then
      return false;
    end if;
    pupil := parts[3]::uuid;
    if not p_write and coalesce(public.can_manage_results(a.class_id, a.subject_id), false) then
      return true;
    end if;
    if p_write then
      -- Only the pupil, in that class, while the work isn't marked yet.
      return exists (select 1 from public.student_user_links sul where sul.user_id = auth.uid() and sul.student_id = pupil)
        and exists (select 1 from public.students s where s.id = pupil and s.class_id = a.class_id)
        and not exists (
          select 1 from public.assignment_submissions x where x.assignment_id = a.id and x.student_id = pupil and x.marked_at is not null
        );
    end if;
    return coalesce(public.portal_sees_student(pupil), false);
  end if;
  return false;
end;
$$;

revoke all on function public.assignment_file_allowed(text, boolean) from public, anon;
grant execute on function public.assignment_file_allowed(text, boolean) to authenticated;

drop policy if exists assignment_files_select on storage.objects;
create policy assignment_files_select
  on storage.objects
  for select
  to authenticated
  using (bucket_id = 'assignment-files' and public.assignment_file_allowed(name, false));

drop policy if exists assignment_files_insert on storage.objects;
create policy assignment_files_insert
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'assignment-files' and public.assignment_file_allowed(name, true));

drop policy if exists assignment_files_update on storage.objects;
create policy assignment_files_update
  on storage.objects
  for update
  to authenticated
  using (bucket_id = 'assignment-files' and public.assignment_file_allowed(name, true))
  with check (bucket_id = 'assignment-files' and public.assignment_file_allowed(name, true));

drop policy if exists assignment_files_delete on storage.objects;
create policy assignment_files_delete
  on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'assignment-files' and public.assignment_file_allowed(name, true));

-- Published results archive (see docs/migrations/20261106_published_results_archive.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Published results archive
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.published_results (
  id uuid primary key default gen_random_uuid(),
  -- Kept (as null) if the class is later deleted or merged; the names below still say which class it was.
  class_id uuid references public.classes(id) on delete set null,
  class_name text not null,
  class_level text not null,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  academic_year_id uuid references public.academic_years(id) on delete set null,
  term_name text not null,
  year_name text,
  -- Set while the results are published; cleared when they are unpublished (the copy stays for the record).
  publication_id uuid references public.result_publications(id) on delete set null,
  published_at timestamptz not null,
  published_by uuid references auth.users(id) on delete set null,
  -- The whole class report as the website builds it (subjects, pupils, welfare, grades, positions).
  report jsonb not null,
  -- One small entry per pupil for the list and the pupil search: id, name, admission_number, final, grade, position.
  pupils jsonb not null default '[]'::jsonb,
  pupil_count int not null default 0,
  final_average numeric,
  saved_at timestamptz not null default now(),
  unique (class_id, academic_term_id)
);

create index if not exists published_results_term_idx on public.published_results(academic_term_id);
create index if not exists published_results_year_idx on public.published_results(academic_year_id);

alter table public.published_results enable row level security;

-- Admins and front desk see every class; a teacher sees the classes they are class teacher of.
create or replace function public.can_view_published_results(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or public.current_role() = 'front_desk'
    or (public.current_role() = 'teacher' and p_class is not null and coalesce(public.teacher_has_class(p_class), false));
$$;

revoke all on function public.can_view_published_results(uuid) from public, anon;
grant execute on function public.can_view_published_results(uuid) to authenticated;

drop policy if exists published_results_select on public.published_results;
create policy published_results_select
  on public.published_results
  for select
  to authenticated
  using (public.can_view_published_results(class_id));

-- Read-only from the browser. The server writes with the service key (which bypasses these rules).
revoke insert, update, delete on public.published_results from anon, authenticated;

-- Lesson notes (see docs/migrations/20261107_lesson_notes.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Lesson notes
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.lesson_notes (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid references public.subjects(id) on delete cascade,
  academic_term_id uuid references public.academic_terms(id) on delete set null,
  week smallint check (week is null or week between 1 and 30),
  topic text not null check (length(btrim(topic)) between 2 and 160),
  body text check (body is null or length(body) <= 50000),
  file_path text,
  file_name text,
  file_type text,
  file_size bigint,
  status text not null default 'draft' check (status in ('draft', 'published')),
  published_at timestamptz,
  author_name text,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  updated_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- A published note has something to read.
  constraint lesson_notes_published_has_content check (status = 'draft' or file_path is not null or nullif(btrim(coalesce(body, '')), '') is not null),
  -- Its file lives in its own folder.
  constraint lesson_notes_file_folder check (file_path is null or file_path like 'notes/' || id::text || '/%')
);

create index if not exists lesson_notes_class_term_idx on public.lesson_notes (class_id, academic_term_id, week);

alter table public.lesson_notes enable row level security;

drop policy if exists lesson_notes_staff_all on public.lesson_notes;
create policy lesson_notes_staff_all
  on public.lesson_notes
  for all
  to authenticated
  using (public.can_manage_results(class_id, subject_id))
  with check (public.can_manage_results(class_id, subject_id));

drop policy if exists lesson_notes_portal_select on public.lesson_notes;
create policy lesson_notes_portal_select
  on public.lesson_notes
  for select
  to authenticated
  using (status = 'published' and public.portal_sees_class(class_id));

-- ---------------------------------------------------------------------------------------------------------------
-- Files (private bucket)
-- ---------------------------------------------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'lesson-notes',
  'lesson-notes',
  false,
  20971520,
  array[
    'application/pdf',
    'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/rtf', 'text/plain',
    'image/jpeg', 'image/png', 'image/webp', 'image/heic'
  ]
)
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Who may read (p_write = false) or write (p_write = true) a file at this path in the lesson-notes bucket.
create or replace function public.lesson_note_file_allowed(p_name text, p_write boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  parts text[] := string_to_array(p_name, '/');
  n public.lesson_notes%rowtype;
begin
  if coalesce(array_length(parts, 1), 0) < 3 or parts[1] <> 'notes'
     or parts[2] !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return false;
  end if;
  select * into n from public.lesson_notes where id = parts[2]::uuid;
  if n.id is null then
    return false;
  end if;
  if coalesce(public.can_manage_results(n.class_id, n.subject_id), false) then
    return true;
  end if;
  return not p_write and n.status = 'published' and coalesce(public.portal_sees_class(n.class_id), false);
end;
$$;

revoke all on function public.lesson_note_file_allowed(text, boolean) from public, anon;
grant execute on function public.lesson_note_file_allowed(text, boolean) to authenticated;

drop policy if exists lesson_note_files_select on storage.objects;
create policy lesson_note_files_select
  on storage.objects
  for select
  to authenticated
  using (bucket_id = 'lesson-notes' and public.lesson_note_file_allowed(name, false));

drop policy if exists lesson_note_files_insert on storage.objects;
create policy lesson_note_files_insert
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'lesson-notes' and public.lesson_note_file_allowed(name, true));

drop policy if exists lesson_note_files_update on storage.objects;
create policy lesson_note_files_update
  on storage.objects
  for update
  to authenticated
  using (bucket_id = 'lesson-notes' and public.lesson_note_file_allowed(name, true))
  with check (bucket_id = 'lesson-notes' and public.lesson_note_file_allowed(name, true));

drop policy if exists lesson_note_files_delete on storage.objects;
create policy lesson_note_files_delete
  on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'lesson-notes' and public.lesson_note_file_allowed(name, true));

-- Online classes (see docs/migrations/20261108_online_classes.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Online classes
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.online_classes (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid references public.subjects(id) on delete cascade,
  academic_term_id uuid references public.academic_terms(id) on delete set null,
  topic text not null check (length(btrim(topic)) between 2 and 160),
  description text check (description is null or length(description) <= 5000),
  starts_at timestamptz not null,
  duration_minutes int not null default 40 check (duration_minutes between 5 and 300),
  platform text not null default 'other' check (platform in ('zoom', 'meet', 'teams', 'other')),
  meeting_url text not null check (meeting_url ~ '^https://[^\s/]+\.[^\s]+$' and length(meeting_url) <= 1000),
  meeting_code text check (meeting_code is null or length(meeting_code) <= 100),
  lesson_note_id uuid references public.lesson_notes(id) on delete set null,
  status text not null default 'scheduled' check (status in ('scheduled', 'cancelled')),
  cancel_reason text check (cancel_reason is null or length(cancel_reason) <= 500),
  author_name text,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  updated_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists online_classes_class_time_idx on public.online_classes (class_id, starts_at desc);

alter table public.online_classes enable row level security;

drop policy if exists online_classes_staff_all on public.online_classes;
create policy online_classes_staff_all
  on public.online_classes
  for all
  to authenticated
  using (public.can_manage_results(class_id, subject_id))
  with check (public.can_manage_results(class_id, subject_id));

drop policy if exists online_classes_portal_select on public.online_classes;
create policy online_classes_portal_select
  on public.online_classes
  for select
  to authenticated
  using (public.portal_sees_class(class_id));

create or replace function public.can_manage_online_class(p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select public.can_manage_results(o.class_id, o.subject_id) from public.online_classes o where o.id = p_class),
    false
  );
$$;

revoke all on function public.can_manage_online_class(uuid) from public, anon;
grant execute on function public.can_manage_online_class(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Attendance
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.online_class_attendance (
  online_class_id uuid not null references public.online_classes(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  joined_at timestamptz,
  joined_by uuid references auth.users(id) on delete set null,
  status text check (status is null or status in ('present', 'late', 'absent')),
  marked_by uuid references auth.users(id) on delete set null,
  marked_at timestamptz,
  primary key (online_class_id, student_id)
);

alter table public.online_class_attendance enable row level security;

drop policy if exists online_class_attendance_staff_all on public.online_class_attendance;
create policy online_class_attendance_staff_all
  on public.online_class_attendance
  for all
  to authenticated
  using (public.can_manage_online_class(online_class_id))
  with check (
    public.can_manage_online_class(online_class_id)
    and exists (
      select 1 from public.online_classes o join public.students s on s.class_id = o.class_id
      where o.id = online_class_id and s.id = student_id
    )
  );

drop policy if exists online_class_attendance_portal_select on public.online_class_attendance;
create policy online_class_attendance_portal_select
  on public.online_class_attendance
  for select
  to authenticated
  using (public.portal_sees_student(student_id));

-- A pupil (or their parent, for them) taps Join: records the first join and returns the meeting link. Open from
-- 15 minutes before the start until the end; never for a cancelled class.
create or replace function public.join_online_class(p_class uuid, p_student uuid)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.online_classes%rowtype;
begin
  if not coalesce(public.portal_sees_student(p_student), false) then
    raise exception 'You can only join for yourself or your own child';
  end if;
  select * into o from public.online_classes where id = p_class;
  if o.id is null then
    raise exception 'This online class has been removed';
  end if;
  if not exists (select 1 from public.students s where s.id = p_student and s.class_id = o.class_id) then
    raise exception 'This online class is for another class';
  end if;
  if o.status = 'cancelled' then
    raise exception 'This online class has been cancelled';
  end if;
  if now() < o.starts_at - interval '15 minutes' then
    raise exception 'It opens 15 minutes before the start time';
  end if;
  if now() > o.starts_at + make_interval(mins => o.duration_minutes) then
    raise exception 'This online class has ended';
  end if;

  insert into public.online_class_attendance (online_class_id, student_id, joined_at, joined_by)
  values (p_class, p_student, now(), auth.uid())
  on conflict (online_class_id, student_id) do update
    set joined_at = coalesce(online_class_attendance.joined_at, excluded.joined_at),
        joined_by = coalesce(online_class_attendance.joined_by, excluded.joined_by);
  return o.meeting_url;
end;
$$;

revoke all on function public.join_online_class(uuid, uuid) from public, anon;
grant execute on function public.join_online_class(uuid, uuid) to authenticated;

-- Notifications (see docs/migrations/20261109_notifications.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Notifications
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  student_id uuid references public.students(id) on delete cascade,
  kind text not null,
  title text not null,
  body text,
  link text check (link is null or link like '/portal/%'),
  ref_id uuid,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create index if not exists notifications_user_idx on public.notifications (user_id, created_at desc);
create index if not exists notifications_unread_idx on public.notifications (user_id) where read_at is null;

alter table public.notifications enable row level security;

drop policy if exists notifications_own_select on public.notifications;
create policy notifications_own_select
  on public.notifications
  for select
  to authenticated
  using (user_id = auth.uid());

-- Written only by the triggers below; read state changes only through mark_notifications_read().
revoke insert, update, delete on public.notifications from anon, authenticated;

create or replace function public.notifications_unread_count()
returns int
language sql
stable
security definer
set search_path = public
as $$
  select count(*)::int from public.notifications where user_id = auth.uid() and read_at is null;
$$;

-- Marks the signed-in person's notifications as read: the ones given, or all of them when p_ids is null.
create or replace function public.mark_notifications_read(p_ids uuid[] default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  n int;
begin
  update public.notifications
  set read_at = now()
  where user_id = auth.uid() and read_at is null and (p_ids is null or id = any(p_ids));
  get diagnostics n = row_count;
  return n;
end;
$$;

revoke all on function public.notifications_unread_count() from public, anon;
revoke all on function public.mark_notifications_read(uuid[]) from public, anon;
grant execute on function public.notifications_unread_count() to authenticated;
grant execute on function public.mark_notifications_read(uuid[]) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Sending
-- ---------------------------------------------------------------------------------------------------------------

-- "Thu 12 Nov, 4:00 pm" in Lagos time.
create or replace function public.notify_when(p_at timestamptz)
returns text
language sql
stable
set search_path = public
as $$
  select to_char(p_at at time zone 'Africa/Lagos', 'Dy FMDD Mon, FMHH12:MI am');
$$;

-- One notification per (person, pupil) for these pupils: the pupil's own login and each parent's. Parents' links
-- open that child (?student_id=). Skipped when the same thing (kind + ref) was sent to them in the last 12 hours, so
-- publishing, unpublishing and publishing again doesn't send it twice.
create or replace function public.notify_pupils(p_students uuid[], p_kind text, p_title text, p_body text, p_path text, p_ref uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.notifications (user_id, student_id, kind, title, body, link, ref_id)
  select r.user_id, r.student_id, p_kind, left(p_title, 200), left(p_body, 500),
         p_path || case when r.via = 'parent' then '?student_id=' || r.student_id::text else '' end,
         p_ref
  from (
    select sul.user_id, sul.student_id, 'pupil' as via
    from public.student_user_links sul
    where sul.student_id = any(p_students)
    union
    select gul.user_id, sg.student_id, 'parent' as via
    from public.student_guardians sg
    join public.guardian_user_links gul on gul.guardian_id = sg.guardian_id
    where sg.student_id = any(p_students)
  ) r
  where r.user_id is not null
    and not exists (
      select 1 from public.notifications x
      where x.user_id = r.user_id and x.student_id = r.student_id and x.kind = p_kind and x.ref_id = p_ref
        and x.created_at > now() - interval '12 hours'
    );
exception when others then
  -- Never stop the teacher's change because a notification couldn't be sent.
  raise warning 'notify_pupils failed: %', sqlerrm;
end;
$$;

-- Everyone in a class (pupils still at school).
create or replace function public.notify_class(p_class uuid, p_kind text, p_title text, p_body text, p_path text, p_ref uuid)
returns void
language sql
security definer
set search_path = public
as $$
  select public.notify_pupils(
    array(select s.id from public.students s where s.class_id = p_class and coalesce(s.status::text, 'active') not in ('withdrawn', 'graduated', 'transferred')),
    p_kind, p_title, p_body, p_path, p_ref
  );
$$;

create or replace function public.subject_label(p_subject uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select name from public.subjects where id = p_subject), 'General');
$$;

-- Internal helpers: only the triggers use them.
revoke all on function public.notify_when(timestamptz) from public, anon, authenticated;
revoke all on function public.notify_pupils(uuid[], text, text, text, text, uuid) from public, anon, authenticated;
revoke all on function public.notify_class(uuid, text, text, text, text, uuid) from public, anon, authenticated;
revoke all on function public.subject_label(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------------------------------------------

-- New assignment or classwork.
create or replace function public.notify_assignment_set()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.notify_class(
    new.class_id,
    'assignment',
    (case when new.kind = 'classwork' then 'New classwork: ' else 'New assignment: ' end) || new.title,
    public.subject_label(new.subject_id) || coalesce(' · Due ' || public.notify_when(new.due_at), ''),
    '/portal/assignments/' || new.id::text,
    new.id
  );
  return new;
end;
$$;

drop trigger if exists assignments_notify on public.assignments;
create trigger assignments_notify
  after insert on public.assignments
  for each row execute function public.notify_assignment_set();

-- Work marked (the first time; changing a mark afterwards doesn't send another).
create or replace function public.notify_submission_marked()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.assignments%rowtype;
begin
  if new.marked_at is null or (tg_op = 'UPDATE' and old.marked_at is not null) then
    return new;
  end if;
  select * into a from public.assignments where id = new.assignment_id;
  perform public.notify_pupils(
    array[new.student_id],
    'assignment_marked',
    'Marked: ' || coalesce(a.title, 'your work'),
    public.subject_label(a.subject_id)
      || coalesce(' · ' || rtrim(to_char(new.score, 'FM999990.##'), '.') || coalesce('/' || rtrim(to_char(a.max_score, 'FM999990.##'), '.'), ''), '')
      || case when new.feedback is not null then ' · The teacher left a comment' else '' end,
    '/portal/assignments/' || new.assignment_id::text,
    new.assignment_id
  );
  return new;
end;
$$;

drop trigger if exists assignment_submissions_notify on public.assignment_submissions;
create trigger assignment_submissions_notify
  after insert or update of marked_at on public.assignment_submissions
  for each row execute function public.notify_submission_marked();

-- Lesson note published.
create or replace function public.notify_lesson_note_published()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status <> 'published' or (tg_op = 'UPDATE' and old.status = 'published') then
    return new;
  end if;
  perform public.notify_class(
    new.class_id,
    'lesson_note',
    'New lesson note: ' || new.topic,
    public.subject_label(new.subject_id) || coalesce(' · Week ' || new.week::text, ''),
    '/portal/lesson-notes/' || new.id::text,
    new.id
  );
  return new;
end;
$$;

drop trigger if exists lesson_notes_notify on public.lesson_notes;
create trigger lesson_notes_notify
  after insert or update of status on public.lesson_notes
  for each row execute function public.notify_lesson_note_published();

-- Online class scheduled, moved, cancelled or back on.
create or replace function public.notify_online_class()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  kind text;
  title text;
  body text := public.subject_label(new.subject_id) || ' · ' || public.notify_when(new.starts_at);
begin
  if tg_op = 'INSERT' then
    if new.status = 'cancelled' then
      return new;
    end if;
    kind := 'online_class';
    title := 'Online class: ' || new.topic;
  elsif new.status = 'cancelled' and old.status <> 'cancelled' then
    kind := 'online_class_cancelled';
    title := 'Cancelled: ' || new.topic;
    body := public.subject_label(new.subject_id) || coalesce(' · ' || new.cancel_reason, '');
  elsif new.status = 'scheduled' and old.status = 'cancelled' then
    kind := 'online_class_on';
    title := 'Back on: ' || new.topic;
  elsif new.status = 'scheduled' and new.starts_at is distinct from old.starts_at then
    kind := 'online_class_moved';
    title := 'New time: ' || new.topic;
    body := body || ' (was ' || public.notify_when(old.starts_at) || ')';
  else
    return new;
  end if;
  perform public.notify_class(new.class_id, kind, title, body, '/portal/online-classes/' || new.id::text, new.id);
  return new;
end;
$$;

drop trigger if exists online_classes_notify on public.online_classes;
create trigger online_classes_notify
  after insert or update of status, starts_at on public.online_classes
  for each row execute function public.notify_online_class();

-- Email through Gmail (see docs/migrations/20261110_email.sql; schedule in 20261110b_email_schedule.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- 1. The connected Gmail account
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.email_settings (
  id boolean primary key default true,
  sender_email text not null,
  refresh_token_enc text not null,
  connected_at timestamptz not null default now(),
  connected_by uuid references auth.users(id) on delete set null,
  last_error text,
  last_error_at timestamptz,
  constraint email_settings_one_row check (id)
);

alter table public.email_settings enable row level security;
revoke all on public.email_settings from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. What each person wants by email
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.email_preferences (
  user_id uuid primary key references auth.users(id) on delete cascade,
  notifications boolean not null default true,
  messages boolean not null default true,
  announcements boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.email_preferences enable row level security;

drop policy if exists email_preferences_own on public.email_preferences;
create policy email_preferences_own
  on public.email_preferences
  for all
  to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- ---------------------------------------------------------------------------------------------------------------
-- 3. The outbox
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.email_outbox (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete cascade,
  to_email text not null,
  to_name text,
  category text not null check (category in ('notification', 'message', 'announcement', 'test')),
  subject text not null,
  heading text not null,
  body text,
  link text check (link is null or link like '/portal/%' or link like '/admin/%'),
  ref_id uuid,
  conversation_id uuid,
  message_at timestamptz,
  priority int not null default 2,
  status text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'failed', 'skipped')),
  attempts int not null default 0,
  last_error text,
  gmail_id text,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  sent_at timestamptz
);

alter table public.email_outbox add column if not exists claimed_at timestamptz;

create index if not exists email_outbox_queue_idx on public.email_outbox (priority, created_at) where status = 'queued';
create index if not exists email_outbox_sent_idx on public.email_outbox (sent_at) where status = 'sent';
create index if not exists email_outbox_user_ref_idx on public.email_outbox (user_id, ref_id, created_at desc);

alter table public.email_outbox enable row level security;
-- Only the website's server (service key) reads and writes it. Admins see the totals through email_status().
revoke all on public.email_outbox from anon, authenticated;

-- The person's email address, if they have one and want this kind of email.
create or replace function public.email_address_for(p_user uuid, p_category text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select u.email
  from auth.users u
  left join public.email_preferences p on p.user_id = u.id
  where u.id = p_user
    and u.email is not null and u.email like '%@%'
    and case p_category
          when 'notification' then coalesce(p.notifications, true)
          when 'message' then coalesce(p.messages, true)
          when 'announcement' then coalesce(p.announcements, true)
          else true
        end;
$$;

create or replace function public.email_display_name(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select nullif(btrim(coalesce(
    (select full_name from public.profiles where id = p_user),
    (select g.full_name from public.guardian_user_links gul join public.guardians g on g.id = gul.guardian_id where gul.user_id = p_user limit 1),
    ''
  )), '');
$$;

-- Adds one email to the queue. Never raises: a problem queueing an email must not stop what caused it.
create or replace function public.email_enqueue(
  p_user uuid, p_category text, p_subject text, p_heading text, p_body text, p_link text, p_ref uuid,
  p_priority int, p_conversation uuid default null, p_message_at timestamptz default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  addr text := public.email_address_for(p_user, p_category);
begin
  if addr is null then
    return;
  end if;
  insert into public.email_outbox (user_id, to_email, to_name, category, subject, heading, body, link, ref_id, priority, conversation_id, message_at)
  values (p_user, addr, public.email_display_name(p_user), p_category, left(p_subject, 200), left(p_heading, 200), left(p_body, 5000), p_link, p_ref, p_priority, p_conversation, p_message_at);
exception when others then
  raise warning 'email_enqueue failed: %', sqlerrm;
end;
$$;

-- Portal notifications → email, for parents only (pupils have the bell). One per parent per thing in 12 hours
-- (a parent of two children in the class gets one email, not two). Announcements are emailed by their own trigger.
create or replace function public.email_from_notification()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.kind = 'announcement' then
    return new;
  end if;
  if not exists (select 1 from public.profiles where id = new.user_id and role = 'parent') then
    return new;
  end if;
  if exists (
    select 1 from public.email_outbox o
    where o.user_id = new.user_id and o.ref_id = new.ref_id and o.category = 'notification' and o.created_at > now() - interval '12 hours'
  ) then
    return new;
  end if;
  perform public.email_enqueue(new.user_id, 'notification', new.title, new.title, new.body, new.link, new.ref_id, 2);
  return new;
exception when others then
  raise warning 'email_from_notification failed: %', sqlerrm;
  return new;
end;
$$;

drop trigger if exists notifications_email on public.notifications;
create trigger notifications_email
  after insert on public.notifications
  for each row execute function public.email_from_notification();

-- New message → email to the people who should read it: the other people in a private conversation, or the parents
-- of the class for a post in its announcements space. Not for the class parents' chat (too many). At most one per
-- conversation every 2 hours per person; skipped at sending time if they've read it by then.
create or replace function public.email_from_chat_message()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.chat_conversations%rowtype;
  r record;
  staff_roles constant text[] := array['super_admin', 'admin', 'teacher', 'front_desk', 'nurse'];
  who text := coalesce(nullif(btrim(new.sender_name), ''), 'Someone at school');
begin
  if new.removed_at is not null then
    return new;
  end if;
  select * into c from public.chat_conversations where id = new.conversation_id;
  if c.id is null or c.kind = 'class_parents' then
    return new;
  end if;

  for r in
    select distinct x.user_id, p.role
    from (
      select m.user_id from public.chat_members m where c.kind = 'direct' and m.conversation_id = c.id
      union
      select gul.user_id
      from public.students s
      join public.student_guardians sg on sg.student_id = s.id
      join public.guardian_user_links gul on gul.guardian_id = sg.guardian_id
      where c.kind = 'class_announcements' and s.class_id = c.class_id and s.status in ('enrolled', 'active')
    ) x
    left join public.profiles p on p.id = x.user_id
    where x.user_id is distinct from new.sender_id
  loop
    if exists (
      select 1 from public.email_outbox o
      where o.user_id = r.user_id and o.conversation_id = c.id and o.category = 'message' and o.created_at > now() - interval '2 hours'
    ) then
      continue;
    end if;
    perform public.email_enqueue(
      r.user_id,
      'message',
      case when c.kind = 'direct' then who || ' sent you a message' else 'New class announcement from ' || who end,
      case when c.kind = 'direct' then who || ' sent you a message' else who || ' posted in the class announcements' end,
      'Open it on the school portal to read it and reply.',
      case when r.role = any(staff_roles) then '/admin/messages/' else '/portal/messages/' end || c.id::text,
      new.id,
      1,
      c.id,
      new.created_at
    );
  end loop;
  return new;
exception when others then
  raise warning 'email_from_chat_message failed: %', sqlerrm;
  return new;
end;
$$;

drop trigger if exists chat_messages_email on public.chat_messages;
create trigger chat_messages_email
  after insert on public.chat_messages
  for each row execute function public.email_from_chat_message();

-- For the website's sending job (service key only): takes up to p_limit queued emails, most important first, and
-- marks them as being sent so two runs never send the same email.
create or replace function public.email_claim(p_limit int)
returns setof public.email_outbox
language sql
security definer
set search_path = public
as $$
  update public.email_outbox o
  set status = 'sending', attempts = o.attempts + 1, claimed_at = now()
  where o.id in (
    select id from public.email_outbox
    where status = 'queued'
    order by priority, created_at
    limit greatest(0, least(p_limit, 100))
    for update skip locked
  )
  returning o.*;
$$;

-- Emails stuck in "sending" (the job stopped half way) go back in the queue after 15 minutes; after 3 tries they fail.
create or replace function public.email_requeue_stuck()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  n int;
begin
  update public.email_outbox
  set status = case when attempts >= 3 then 'failed' else 'queued' end,
      last_error = coalesce(last_error, 'Stopped while sending')
  where status = 'sending' and claimed_at < now() - interval '15 minutes';
  get diagnostics n = row_count;
  return n;
end;
$$;

-- For admins: is Gmail connected, and how is sending going?
create or replace function public.email_status()
returns table (sender_email text, connected_at timestamptz, last_error text, last_error_at timestamptz, sent_24h int, queued int, failed_7d int)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can see email settings';
  end if;
  return query
  select s.sender_email, s.connected_at, s.last_error, s.last_error_at,
         (select count(*)::int from public.email_outbox where status = 'sent' and sent_at > now() - interval '24 hours'),
         (select count(*)::int from public.email_outbox where status in ('queued', 'sending')),
         (select count(*)::int from public.email_outbox where status = 'failed' and created_at > now() - interval '7 days')
  from (select 1) one
  left join public.email_settings s on true;
end;
$$;

revoke all on function public.email_address_for(uuid, text) from public, anon, authenticated;
revoke all on function public.email_display_name(uuid) from public, anon, authenticated;
revoke all on function public.email_enqueue(uuid, text, text, text, text, text, uuid, int, uuid, timestamptz) from public, anon, authenticated;
revoke all on function public.email_claim(int) from public, anon, authenticated;
revoke all on function public.email_requeue_stuck() from public, anon, authenticated;
revoke all on function public.email_status() from public, anon;
grant execute on function public.email_status() to authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.email_claim(int) to service_role;
    grant execute on function public.email_requeue_stuck() to service_role;
    grant execute on function public.email_enqueue(uuid, text, text, text, text, text, uuid, int, uuid, timestamptz) to service_role;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. School announcements
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 160),
  body text not null check (length(btrim(body)) between 2 and 10000),
  audience text not null check (audience in ('school', 'level', 'class')),
  level public.school_level,
  class_id uuid references public.classes(id) on delete cascade,
  send_email boolean not null default true,
  author_name text,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  constraint announcements_audience_shape check (
    (audience = 'school' and level is null and class_id is null)
    or (audience = 'level' and level is not null and class_id is null)
    or (audience = 'class' and class_id is not null)
  )
);

create index if not exists announcements_created_idx on public.announcements (created_at desc);

alter table public.announcements enable row level security;

-- The pupils an announcement is for (still at school).
create or replace function public.announcement_pupils(p_audience text, p_level public.school_level, p_class uuid)
returns setof uuid
language sql
stable
security definer
set search_path = public
as $$
  select s.id
  from public.students s
  left join public.classes c on c.id = s.class_id
  where s.status in ('enrolled', 'active')
    and (
      p_audience = 'school'
      or (p_audience = 'level' and c.level = p_level)
      or (p_audience = 'class' and s.class_id = p_class)
    );
$$;

create or replace function public.portal_sees_announcement(p_announcement uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.announcements a
    cross join lateral public.announcement_pupils(a.audience, a.level, a.class_id) as pupil(id)
    where a.id = p_announcement and coalesce(public.portal_sees_student(pupil.id), false)
  );
$$;

revoke all on function public.announcement_pupils(text, public.school_level, uuid) from public, anon, authenticated;
revoke all on function public.portal_sees_announcement(uuid) from public, anon;
grant execute on function public.portal_sees_announcement(uuid) to authenticated;

drop policy if exists announcements_admin_all on public.announcements;
create policy announcements_admin_all
  on public.announcements
  for all
  to authenticated
  using (coalesce(public.is_admin(), false))
  with check (coalesce(public.is_admin(), false));

drop policy if exists announcements_staff_select on public.announcements;
create policy announcements_staff_select
  on public.announcements
  for select
  to authenticated
  using (coalesce(public.is_staff(), false));

drop policy if exists announcements_portal_select on public.announcements;
create policy announcements_portal_select
  on public.announcements
  for select
  to authenticated
  using (public.portal_sees_announcement(id));

-- A new announcement: a portal notification for every pupil (and parent) it's for, and, if ticked, an email to each
-- parent once (not once per child).
create or replace function public.announcement_sent()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  pupils uuid[] := array(select public.announcement_pupils(new.audience, new.level, new.class_id));
  r record;
begin
  perform public.notify_pupils(pupils, 'announcement', new.title, left(regexp_replace(new.body, '\s+', ' ', 'g'), 160), '/portal/announcements/' || new.id::text, new.id);
  if new.send_email then
    for r in
      select distinct gul.user_id
      from public.student_guardians sg
      join public.guardian_user_links gul on gul.guardian_id = sg.guardian_id
      where sg.student_id = any(pupils)
    loop
      perform public.email_enqueue(r.user_id, 'announcement', new.title, new.title, new.body, '/portal/announcements/' || new.id::text, new.id, 3);
    end loop;
  end if;
  return new;
exception when others then
  raise warning 'announcement_sent failed: %', sqlerrm;
  return new;
end;
$$;

drop trigger if exists announcements_sent on public.announcements;
create trigger announcements_sent
  after insert on public.announcements
  for each row execute function public.announcement_sent();

-- How many parents an announcement would email (shown before sending).
create or replace function public.announcement_reach(p_audience text, p_level public.school_level, p_class uuid)
returns table (pupils int, parents int, parents_with_email int)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can send announcements';
  end if;
  return query
  with p as (select public.announcement_pupils(p_audience, p_level, p_class) as id),
  parents as (
    select distinct gul.user_id
    from p join public.student_guardians sg on sg.student_id = p.id
    join public.guardian_user_links gul on gul.guardian_id = sg.guardian_id
  )
  select (select count(*)::int from p),
         (select count(*)::int from parents),
         (select count(*)::int from parents where public.email_address_for(parents.user_id, 'announcement') is not null);
end;
$$;

revoke all on function public.announcement_reach(text, public.school_level, uuid) from public, anon;
grant execute on function public.announcement_reach(text, public.school_level, uuid) to authenticated;

-- Management pack history (see docs/migrations/20261111_management_pack_history.sql)
create table if not exists public.mi_pack_snapshots (
  id uuid primary key default gen_random_uuid(),
  view text not null check (view in ('week', 'month')),
  -- The Monday ("2026-11-09") for a week, "2026-11" for a month.
  period_key text not null,
  period_start date not null,
  period_end date not null,
  -- The whole pack (figures, comparisons, notes) as it was shown when saved.
  data jsonb not null,
  source text not null default 'automatic' check (source in ('automatic', 'manual')),
  saved_by uuid references auth.users(id) on delete set null,
  saved_by_name text,
  saved_at timestamptz not null default now(),
  unique (view, period_key)
);

create index if not exists mi_pack_snapshots_view_start_idx on public.mi_pack_snapshots(view, period_start desc);

alter table public.mi_pack_snapshots enable row level security;

drop policy if exists mi_pack_snapshots_admin_select on public.mi_pack_snapshots;
create policy mi_pack_snapshots_admin_select on public.mi_pack_snapshots
  for select to authenticated
  using (coalesce(public.is_admin(), false));

-- Read only for everyone signed in. Only the website's nightly job (service key, which bypasses these rules) writes.
drop policy if exists mi_pack_snapshots_admin_insert on public.mi_pack_snapshots;
drop policy if exists mi_pack_snapshots_admin_update on public.mi_pack_snapshots;
revoke insert, update, delete on public.mi_pack_snapshots from anon, authenticated;
revoke all on public.mi_pack_snapshots from anon;

-- Star of the week videos (see docs/migrations/20261112_star_videos.sql)
alter table public.class_subjects add column if not exists is_major boolean not null default false;

-- At most two major subjects per class.
create or replace function public.class_subjects_major_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.is_major and (
    select count(*) from public.class_subjects
    where class_id = new.class_id and is_major and subject_id <> new.subject_id
  ) >= 2 then
    raise exception 'A class can have at most two major subjects';
  end if;
  return new;
end;
$$;

drop trigger if exists class_subjects_major_limit on public.class_subjects;
create trigger class_subjects_major_limit
  before insert or update of is_major on public.class_subjects
  for each row execute function public.class_subjects_major_limit();

-- Admins set a class's major subjects in one go (clears the old ones first, so swapping never trips the limit).
create or replace function public.set_class_major_subjects(p_class uuid, p_subjects uuid[])
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  wanted uuid[] := coalesce(p_subjects, '{}'::uuid[]);
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can choose major subjects';
  end if;
  if cardinality(wanted) > 2 then
    raise exception 'A class can have at most two major subjects';
  end if;
  if exists (
    select 1 from unnest(wanted) w(id)
    where not exists (select 1 from public.class_subjects cs where cs.class_id = p_class and cs.subject_id = w.id)
  ) then
    raise exception 'Choose subjects this class takes';
  end if;
  update public.class_subjects set is_major = false where class_id = p_class and is_major;
  update public.class_subjects set is_major = true where class_id = p_class and subject_id = any(wanted);
end;
$$;

revoke all on function public.set_class_major_subjects(uuid, uuid[]) from public, anon;
grant execute on function public.set_class_major_subjects(uuid, uuid[]) to authenticated;

create table if not exists public.star_videos (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.classes(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  -- The Monday of the week (Lagos).
  week_start date not null check (extract(isodow from week_start) = 1),
  student_id uuid not null references public.students(id) on delete cascade,
  video_url text not null check (video_url ~* '^https://[^[:space:]]+$' and length(video_url) <= 1000),
  reason text check (reason is null or length(reason) <= 500),
  academic_term_id uuid references public.academic_terms(id) on delete set null,
  author_name text,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (class_id, subject_id, week_start)
);

create index if not exists star_videos_week_idx on public.star_videos(week_start);
create index if not exists star_videos_student_idx on public.star_videos(student_id);

drop trigger if exists star_videos_set_updated_at on public.star_videos;
create trigger star_videos_set_updated_at
  before update on public.star_videos
  for each row execute procedure public.set_updated_at();

-- A video must be for one of the class's major subjects and a pupil in that class.
create or replace function public.star_video_valid(p_class uuid, p_subject uuid, p_student uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.class_subjects where class_id = p_class and subject_id = p_subject and is_major)
     and exists (select 1 from public.students where id = p_student and class_id = p_class);
$$;

revoke all on function public.star_video_valid(uuid, uuid, uuid) from public, anon;
grant execute on function public.star_video_valid(uuid, uuid, uuid) to authenticated;

alter table public.star_videos enable row level security;

drop policy if exists star_videos_staff_select on public.star_videos;
create policy star_videos_staff_select on public.star_videos
  for select to authenticated
  using (public.can_manage_results(class_id, subject_id));

drop policy if exists star_videos_staff_insert on public.star_videos;
create policy star_videos_staff_insert on public.star_videos
  for insert to authenticated
  with check (public.can_manage_results(class_id, subject_id) and public.star_video_valid(class_id, subject_id, student_id));

drop policy if exists star_videos_staff_update on public.star_videos;
create policy star_videos_staff_update on public.star_videos
  for update to authenticated
  using (public.can_manage_results(class_id, subject_id))
  with check (public.can_manage_results(class_id, subject_id) and public.star_video_valid(class_id, subject_id, student_id));

drop policy if exists star_videos_staff_delete on public.star_videos;
create policy star_videos_staff_delete on public.star_videos
  for delete to authenticated
  using (public.can_manage_results(class_id, subject_id));

drop policy if exists star_videos_portal_select on public.star_videos;
create policy star_videos_portal_select on public.star_videos
  for select to authenticated
  using (public.portal_sees_student(student_id));

revoke all on public.star_videos from anon;

-- Tell the pupil and their parents (bell, email, phone) when their child is chosen, or when the video changes to
-- another child. A new link for the same child doesn't notify again.
create or replace function public.notify_star_video()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  first_name text;
  subject text := public.subject_label(new.subject_id);
begin
  if tg_op = 'UPDATE' and old.student_id = new.student_id then
    return new;
  end if;
  select s.first_name into first_name from public.students s where s.id = new.student_id;
  perform public.notify_pupils(
    array[new.student_id],
    'star_video',
    coalesce(first_name, 'Your child') || ' is a star of the week in ' || subject || '!',
    coalesce(nullif(new.reason, ''), coalesce(new.author_name, 'The teacher') || ' shared a video of ' || coalesce(first_name, 'your child') || ' doing well this week.'),
    '/portal/star-videos',
    new.id
  );
  return new;
exception when others then
  raise warning 'notify_star_video failed: %', sqlerrm;
  return new;
end;
$$;

drop trigger if exists star_videos_notify on public.star_videos;
create trigger star_videos_notify
  after insert or update of student_id on public.star_videos
  for each row execute function public.notify_star_video();

-- Record who did what (see docs/migrations/20261113_record_who_did_what.sql)
alter table public.teacher_class_assignments
  add column if not exists assigned_by uuid references auth.users(id) on delete set null default auth.uid();
alter table public.teacher_subject_assignments
  add column if not exists assigned_by uuid references auth.users(id) on delete set null default auth.uid();

alter table public.welfare_incidents alter column reported_by set default auth.uid();
alter table public.welfare_discipline_records alter column reported_by set default auth.uid();
alter table public.finance_payment_transactions alter column received_by set default auth.uid();
alter table public.finance_expenses alter column created_by set default auth.uid();
alter table public.finance_invoices alter column created_by set default auth.uid();

-- Registers are saved as upserts: stamp the person on a new mark and when a mark changes.
create or replace function public.student_attendance_stamp_recorder()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if auth.uid() is not null and (tg_op = 'INSERT' or new.status is distinct from old.status or old.recorded_by is null) then
    new.recorded_by := auth.uid();
  end if;
  return new;
end;
$$;

drop trigger if exists student_attendance_stamp_recorder on public.student_attendance;
create trigger student_attendance_stamp_recorder
  before insert or update on public.student_attendance
  for each row execute function public.student_attendance_stamp_recorder();

-- ---------------------------------------------------------------------------------------------------------------
-- Phone notifications (see docs/migrations/20261111_push_notifications.sql; sending: 20261111b_push_sending.sql)
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique check (endpoint like 'https://%' and length(endpoint) <= 1000),
  p256dh text not null check (length(p256dh) between 20 and 200),
  auth text not null check (length(auth) between 8 and 100),
  user_agent text check (user_agent is null or length(user_agent) <= 400),
  created_at timestamptz not null default now(),
  last_used_at timestamptz
);

create index if not exists push_subscriptions_user_idx on public.push_subscriptions (user_id);

alter table public.push_subscriptions enable row level security;

drop policy if exists push_subscriptions_own_select on public.push_subscriptions;
create policy push_subscriptions_own_select
  on public.push_subscriptions
  for select
  to authenticated
  using (user_id = auth.uid());

drop policy if exists push_subscriptions_own_delete on public.push_subscriptions;
create policy push_subscriptions_own_delete
  on public.push_subscriptions
  for delete
  to authenticated
  using (user_id = auth.uid());

-- Saved only through push_subscribe(); people can read and remove their own.
revoke insert, update on public.push_subscriptions from anon, authenticated;
revoke all on public.push_subscriptions from anon;
grant select, delete on public.push_subscriptions to authenticated;

-- Saves this phone for the signed-in person. If the phone was saved for someone else (a shared phone, or a sign-out
-- and sign-in), it moves to this person. p_old_endpoint: the phone's previous address when the phone renewed it.
-- Keeps at most 10 phones per person (the oldest go first).
create or replace function public.push_subscribe(
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_user_agent text default null,
  p_old_endpoint text default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'Please sign in again.';
  end if;
  if p_old_endpoint is not null and p_old_endpoint <> p_endpoint then
    delete from public.push_subscriptions where endpoint = p_old_endpoint and user_id = me;
  end if;
  insert into public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent)
  values (me, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 400))
  on conflict (endpoint) do update
    set user_id = excluded.user_id,
        p256dh = excluded.p256dh,
        auth = excluded.auth,
        user_agent = excluded.user_agent,
        created_at = case when push_subscriptions.user_id = excluded.user_id then push_subscriptions.created_at else now() end;
  delete from public.push_subscriptions
  where user_id = me
    and id not in (select id from public.push_subscriptions where user_id = me order by created_at desc limit 10);
  return true;
end;
$$;

revoke all on function public.push_subscribe(text, text, text, text, text) from public, anon;
grant execute on function public.push_subscribe(text, text, text, text, text) to authenticated;

-- Alerts waiting to be sent (server only: no grants for signed-in people).
create table if not exists public.push_outbox (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null unique references public.notifications(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  attempts int not null default 0
);

create index if not exists push_outbox_waiting_idx on public.push_outbox (created_at);

alter table public.push_outbox enable row level security;
revoke all on public.push_outbox from anon, authenticated;

-- Asks the website to send waiting alerts now (once per database transaction, so a class of 30 is one request).
-- Needs pg_net and the two Vault entries made by 20261111b_push_sending.sql; until then it quietly does nothing and
-- the alerts wait. p_force: skip the once-per-transaction check (the backup job uses it).
create or replace function public.push_kick(p_force boolean default false)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
  v_secret text;
begin
  if not p_force then
    if coalesce(current_setting('app.push_kicked', true), '') = 'on' then
      return;
    end if;
    perform set_config('app.push_kicked', 'on', true);
  end if;
  if not exists (select 1 from public.push_outbox) then
    return;
  end if;
  if to_regnamespace('net') is null or to_regclass('vault.decrypted_secrets') is null then
    return;
  end if;
  execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'greenfield_push_send_url'$q$ into v_url;
  execute $q$select decrypted_secret from vault.decrypted_secrets where name = 'greenfield_cron_secret'$q$ into v_secret;
  if v_url is null or v_secret is null then
    return;
  end if;
  -- pg_net sends after this transaction commits, so the website sees the new alerts.
  execute 'select net.http_post(url := $1, headers := $2, body := $3, timeout_milliseconds := 55000)'
    using v_url,
          jsonb_build_object('Authorization', 'Bearer ' || v_secret, 'Content-Type', 'application/json'),
          '{}'::jsonb;
exception when others then
  raise warning 'push_kick failed: %', sqlerrm;
end;
$$;

revoke all on function public.push_kick(boolean) from public, anon, authenticated;

-- New portal notification → an alert on each phone the person has turned on.
create or replace function public.push_from_notification()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.push_subscriptions where user_id = new.user_id) then
    return new;
  end if;
  insert into public.push_outbox (notification_id, user_id) values (new.id, new.user_id)
  on conflict (notification_id) do nothing;
  perform public.push_kick(false);
  return new;
exception when others then
  raise warning 'push_from_notification failed: %', sqlerrm;
  return new;
end;
$$;

revoke all on function public.push_from_notification() from public, anon, authenticated;

drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push
  after insert on public.notifications
  for each row execute function public.push_from_notification();

-- The sending job takes up to p_limit waiting alerts (other runs skip them), with what to show and the person's
-- unread count for the app badge. Alerts older than a day, already read, or tried 3 times are dropped first.
-- A taken alert that isn't finished within 2 minutes can be taken again.
create or replace function public.push_claim(p_limit int default 100)
returns table (
  outbox_id uuid,
  notification_id uuid,
  user_id uuid,
  kind text,
  title text,
  body text,
  ref_id uuid,
  unread int
)
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.push_outbox o
  where o.created_at < now() - interval '1 day'
     or o.attempts >= 3
     or exists (select 1 from public.notifications n where n.id = o.notification_id and n.read_at is not null);

  return query
  with picked as (
    select o.id
    from public.push_outbox o
    where o.claimed_at is null or o.claimed_at < now() - interval '2 minutes'
    order by o.created_at
    limit greatest(1, least(coalesce(p_limit, 100), 500))
    for update skip locked
  ),
  taken as (
    update public.push_outbox o
    set claimed_at = now(), attempts = o.attempts + 1
    from picked
    where o.id = picked.id
    returning o.id, o.notification_id, o.user_id
  )
  select t.id, n.id, t.user_id, n.kind, n.title, n.body, n.ref_id,
         (select count(*)::int from public.notifications u where u.user_id = t.user_id and u.read_at is null)
  from taken t
  join public.notifications n on n.id = t.notification_id;
end;
$$;

-- Finished alerts (sent, or the phone is gone) are removed; the rest stay to be tried again.
create or replace function public.push_done(p_ids uuid[])
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.push_outbox where id = any(p_ids);
$$;

revoke all on function public.push_claim(int) from public, anon, authenticated;
revoke all on function public.push_done(uuid[]) from public, anon, authenticated;
grant execute on function public.push_claim(int) to service_role;
grant execute on function public.push_done(uuid[]) to service_role;
grant select, update, delete on public.push_subscriptions to service_role;

-- Lock role changes and log them (see docs/migrations/20261111_lock_role_changes.sql)

create table if not exists public.role_change_log (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  user_name text,
  old_role public.app_role,
  new_role public.app_role,
  changed_by uuid,
  changed_by_name text,
  changed_at timestamptz not null default now()
);

create index if not exists role_change_log_changed_at_idx on public.role_change_log (changed_at desc);
create index if not exists role_change_log_user_idx on public.role_change_log (user_id, changed_at desc);

alter table public.role_change_log enable row level security;

drop policy if exists "role_change_log_admin_read" on public.role_change_log;
create policy "role_change_log_admin_read"
  on public.role_change_log
  for select
  to authenticated
  using (coalesce(public.is_admin(), false));

revoke insert, update, delete, truncate on public.role_change_log from anon, authenticated;
grant select on public.role_change_log to authenticated;

-- True for the server key and the SQL editor (no signed-in user, not the public key).
create or replace function public.role_change_trusted_caller()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is null
     and coalesce(nullif(auth.role(), ''), 'service_role') not in ('anon', 'authenticated');
$$;

revoke all on function public.role_change_trusted_caller() from public, anon, authenticated;

-- The plain-language reason a role change is refused, or NULL when it is allowed.
-- Mirrors roleChangeProblem() in src/lib/roles.ts; keep the two in step.
create or replace function public.role_change_problem(
  p_actor uuid,
  p_actor_role public.app_role,
  p_target uuid,
  p_old public.app_role,
  p_new public.app_role
)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when p_old is not distinct from p_new then null
    when p_actor_role is null or p_actor_role not in ('super_admin', 'admin') then
      'Only an admin can change roles.'
    when p_actor = p_target then
      'You cannot change your own role. Ask another admin.'
    when p_actor_role = 'super_admin' then null
    when p_old in ('super_admin', 'admin') then
      'Only a super admin can change the role of an admin or super admin.'
    when p_new in ('super_admin', 'admin') then
      'Only a super admin can make someone an admin or super admin.'
    else null
  end;
$$;

revoke all on function public.role_change_problem(uuid, public.app_role, uuid, public.app_role, public.app_role)
  from public, anon, authenticated;

create or replace function public.profiles_guard_role()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  trusted boolean := coalesce(public.role_change_trusted_caller(), false);
  actor uuid := auth.uid();
  actor_role public.app_role;
  old_role public.app_role;
  problem text;
begin
  if tg_op = 'DELETE' then
    old_role := old.role;
  elsif tg_op = 'UPDATE' then
    old_role := old.role;
  else
    old_role := null;
  end if;

  if not trusted then
    select p.role into actor_role from public.profiles p where p.id = actor;

    if tg_op = 'UPDATE' then
      -- People who are not admins may only edit their own name and photo.
      if actor_role is null or actor_role not in ('super_admin', 'admin') then
        if new.id is distinct from old.id
           or new.email is distinct from old.email
           or new.created_at is distinct from old.created_at then
          raise exception 'You can only change your own name and photo.' using errcode = '42501';
        end if;
      end if;
      problem := public.role_change_problem(actor, actor_role, old.id, old.role, new.role);
    elsif tg_op = 'INSERT' then
      -- New accounts start as parents. Anything else is a role change from parent.
      problem := public.role_change_problem(actor, actor_role, new.id, 'parent', new.role);
    else
      -- Removing someone's profile takes their role away.
      if old.role in ('super_admin', 'admin') or actor = old.id then
        problem := public.role_change_problem(actor, actor_role, old.id, old.role, 'parent');
      end if;
    end if;

    if problem is not null then
      raise exception '%', problem using errcode = '42501';
    end if;
  end if;

  -- The school must always keep at least one super admin.
  if old_role = 'super_admin' and (tg_op = 'DELETE' or new.role is distinct from 'super_admin') then
    perform pg_advisory_xact_lock(hashtext('greenfield_last_super_admin'));
    if not exists (select 1 from public.profiles p where p.role = 'super_admin' and p.id <> old.id) then
      raise exception 'This is the last super admin. Make someone else a super admin first.' using errcode = '42501';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

revoke all on function public.profiles_guard_role() from public, anon, authenticated;

drop trigger if exists profiles_guard_role on public.profiles;
create trigger profiles_guard_role
  before insert or update or delete on public.profiles
  for each row execute procedure public.profiles_guard_role();

create or replace function public.profiles_log_role_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor uuid := auth.uid();
begin
  if new.role is distinct from old.role then
    insert into public.role_change_log (user_id, user_name, old_role, new_role, changed_by, changed_by_name)
    values (
      new.id,
      coalesce(nullif(new.full_name, ''), new.email),
      old.role,
      new.role,
      actor,
      (select coalesce(nullif(p.full_name, ''), p.email) from public.profiles p where p.id = actor)
    );
  end if;
  return new;
end;
$$;

revoke all on function public.profiles_log_role_change() from public, anon, authenticated;

drop trigger if exists profiles_log_role_change on public.profiles;
create trigger profiles_log_role_change
  after update of role on public.profiles
  for each row execute procedure public.profiles_log_role_change();

-- Result sheets: admins and teachers only (see docs/migrations/20261111b_results_admins_and_teachers.sql)
-- Result sheets: admins and teachers only. Run AFTER 20261111_lock_role_changes.sql (either order works).
--
-- Until now, front desk and nurse accounts could open, fill in and change every result sheet (columns and scores)
-- and publish results, like an admin. The school decided only admins and teachers work on results:
--   * admins: every class and subject (unchanged);
--   * teachers: only the subjects they teach in their classes (unchanged);
--   * front desk and nurse: no access to result sheet columns or scores, and cannot publish results.
-- Front desk can still read the Published results archive (finished, published report cards), as before.
-- Assignments, lesson notes, online classes and star videos are NOT changed by this update.
--
-- Safe to run twice. The SQL editor may warn about "destructive operations": they are the "drop policy if exists"
-- lines that replace the old rules. Nothing is deleted.

-- ---------------------------------------------------------------------------------------------------------------
-- Who may work on a result sheet: admins, and teachers for the subjects they teach in that class.
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.can_edit_results(p_class uuid, p_subject uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (public.current_role() is not distinct from 'teacher' and coalesce(public.teacher_teaches(p_class, p_subject), false));
$$;

-- Same check for one result column, looked up without going through academic_assessments' own rules.
create or replace function public.can_manage_assessment(p_assessment uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select public.can_edit_results(a.class_id, a.subject_id) from public.academic_assessments a where a.id = p_assessment),
    false
  );
$$;

revoke all on function public.can_edit_results(uuid, uuid) from public, anon;
revoke all on function public.can_manage_assessment(uuid) from public, anon;
-- Policies run as the signed-in user, so the user needs execute on the helpers they call.
grant execute on function public.can_edit_results(uuid, uuid) to authenticated;
grant execute on function public.can_manage_assessment(uuid) to authenticated;

-- Result columns (and the scores below, through can_manage_assessment).
drop policy if exists academic_assessments_staff_all on public.academic_assessments;
create policy academic_assessments_staff_all
  on public.academic_assessments
  for all
  to authenticated
  using (public.can_edit_results(class_id, subject_id))
  with check (public.can_edit_results(class_id, subject_id));

drop policy if exists academic_assessment_scores_staff_all on public.academic_assessment_scores;
create policy academic_assessment_scores_staff_all
  on public.academic_assessment_scores
  for all
  to authenticated
  using (public.can_manage_assessment(assessment_id))
  with check (public.can_manage_assessment(assessment_id));

-- Publishing: admins, or the class teacher. Only admins may unpublish (unpublish_term_results, with a reason).
drop policy if exists result_publications_staff_write on public.result_publications;
create policy result_publications_staff_write
  on public.result_publications
  for insert
  to authenticated
  with check (coalesce(public.is_admin(), false) or coalesce(public.teacher_has_class(class_id), false));

drop policy if exists result_publications_staff_update on public.result_publications;
create policy result_publications_staff_update
  on public.result_publications
  for update
  to authenticated
  using (coalesce(public.is_admin(), false) or coalesce(public.teacher_has_class(class_id), false))
  with check (coalesce(public.is_admin(), false) or coalesce(public.teacher_has_class(class_id), false));

-- Deactivating pupils, with a reason (issue 11) (see docs/migrations/20261113b_student_deactivation.sql)

alter type public.student_status add value if not exists 'inactive';

alter table public.students add column if not exists deactivation_reason text;
alter table public.students add column if not exists deactivation_note text;
alter table public.students add column if not exists deactivated_at timestamptz;
alter table public.students add column if not exists deactivated_by uuid references auth.users(id) on delete set null;
alter table public.students add column if not exists status_before_deactivation text;
alter table public.students add column if not exists duplicate_of uuid references public.students(id) on delete set null;
alter table public.students add column if not exists class_before_deactivation uuid;

alter table public.students drop constraint if exists students_deactivation_reason_check;
alter table public.students add constraint students_deactivation_reason_check
  check (deactivation_reason is null or deactivation_reason in ('duplicate','test_record','left_school','transferred','graduated','other'));

create table if not exists public.student_status_log (
  id uuid primary key default gen_random_uuid(),
  student_id uuid references public.students(id) on delete set null,
  student_name text not null,
  admission_number text,
  action text not null check (action in ('deactivated','reactivated','deleted')),
  reason text check (reason is null or reason in ('duplicate','test_record','left_school','transferred','graduated','other')),
  reason_other text,
  kept_student_id uuid references public.students(id) on delete set null,
  status_from text,
  status_to text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);
create index if not exists student_status_log_student_idx on public.student_status_log(student_id, created_at desc);
create index if not exists student_status_log_created_idx on public.student_status_log(created_at desc);

alter table public.student_status_log enable row level security;
drop policy if exists student_status_log_admin_read on public.student_status_log;
create policy student_status_log_admin_read on public.student_status_log
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete on public.student_status_log from anon, authenticated;

-- Parents see their children, except records deactivated as duplicates, test records or other.
drop policy if exists "students_parent_select" on public.students;
create policy "students_parent_select"
  on public.students
  for select
  to authenticated
  using (
    students.status::text <> 'inactive'
    and exists (
      select 1
      from public.guardian_user_links gul
      join public.student_guardians sg on sg.guardian_id = gul.guardian_id
      where gul.user_id = auth.uid()
        and sg.student_id = students.id
    )
  );

-- Guard: leaving or re-joining only through the functions below (they set app.student_status_change).
create or replace function public.students_guard_status()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.status is distinct from old.status
    and (old.status::text in ('graduated','withdrawn','transferred','inactive')
         or new.status::text in ('graduated','withdrawn','transferred','inactive'))
    and coalesce(current_setting('app.student_status_change', true), '') <> 'on' then
    raise exception 'To mark a pupil as left, graduated or inactive (or bring them back), use Deactivate / Reactivate on the pupil''s page so the reason is recorded.';
  end if;
  return new;
end;
$$;

drop trigger if exists students_guard_status on public.students;
create trigger students_guard_status
  before update of status on public.students
  for each row execute function public.students_guard_status();

-- Who is doing it, for the log.
create or replace function public.student_log_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(trim(full_name), ''), email, 'Admin') from public.profiles where id = auth.uid();
$$;
revoke all on function public.student_log_actor_name() from public, anon, authenticated;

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
    -- The family keeps access through the record kept.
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
         class_id = case when v_to = 'inactive' then null else s.class_id end,
         class_before_deactivation = case when v_to = 'inactive' then s.class_id else null end,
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

create or replace function public.reactivate_student(p_student uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  v_to text;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can reactivate pupils';
  end if;
  select * into s from public.students where id = p_student for update;
  if not found then
    raise exception 'This pupil record no longer exists';
  end if;
  if s.status::text not in ('graduated','withdrawn','transferred','inactive') then
    raise exception 'This pupil is not deactivated';
  end if;

  v_to := coalesce(nullif(s.status_before_deactivation, ''), 'active');
  if v_to in ('graduated','withdrawn','transferred','inactive') then
    v_to := 'active';
  end if;

  perform set_config('app.student_status_change', 'on', true);
  update public.students
     set status = v_to::public.student_status,
         class_id = case
           when s.class_before_deactivation is not null
                and exists (select 1 from public.classes c where c.id = s.class_before_deactivation)
             then s.class_before_deactivation
           else s.class_id
         end,
         class_before_deactivation = null,
         status_before_deactivation = null,
         deactivation_reason = null,
         deactivation_note = null,
         deactivated_at = null,
         deactivated_by = null,
         duplicate_of = null
   where id = p_student;
  perform set_config('app.student_status_change', 'off', true);

  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, reason_other, status_from, status_to, done_by, done_by_name)
  values
    (p_student, trim(concat_ws(' ', s.first_name, s.last_name)), s.admission_number, 'reactivated',
     s.deactivation_reason, s.deactivation_note, s.status::text, v_to, auth.uid(), public.student_log_actor_name());
end;
$$;

revoke all on function public.reactivate_student(uuid) from public, anon;
grant execute on function public.reactivate_student(uuid) to authenticated;

-- What is attached to a pupil record, table by table (every table that points at students), except links that
-- only set the record up: parents, the pupil's own login, automatic notifications and the status log itself.
create or replace function public.student_usage(p_student uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r record;
  n bigint;
  out jsonb := '{}'::jsonb;
begin
  if not coalesce(public.is_admin(), false) then
    return null;
  end if;
  for r in
    select c.conrelid::regclass::text as tbl, a.attname as col
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f'
      and c.confrelid = 'public.students'::regclass
      and array_length(c.conkey, 1) = 1
      and c.conrelid <> 'public.students'::regclass
  loop
    if r.tbl in ('student_guardians','public.student_guardians','student_user_links','public.student_user_links',
                 'student_status_log','public.student_status_log','notifications','public.notifications') then
      continue;
    end if;
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_student;
    if n > 0 then
      out := out || jsonb_build_object(replace(r.tbl, 'public.', ''), coalesce((out ->> replace(r.tbl, 'public.', ''))::bigint, 0) + n);
    end if;
  end loop;
  return out;
end;
$$;

revoke all on function public.student_usage(uuid) from public, anon;
grant execute on function public.student_usage(uuid) to authenticated;

create or replace function public.delete_student(p_student uuid, p_confirm_name text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  usage jsonb;
  v_name text;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can delete pupil records';
  end if;
  select * into s from public.students where id = p_student for update;
  if not found then
    raise exception 'This pupil record no longer exists';
  end if;
  if s.status::text <> 'inactive' or coalesce(s.deactivation_reason, '') not in ('duplicate','test_record') then
    raise exception 'Only records deactivated as a duplicate or a test record can be deleted. Deactivate it first.';
  end if;
  v_name := trim(concat_ws(' ', s.first_name, s.last_name));
  if lower(regexp_replace(trim(coalesce(p_confirm_name, '')), '\s+', ' ', 'g')) <> lower(regexp_replace(v_name, '\s+', ' ', 'g')) then
    raise exception 'Type the pupil''s name exactly as shown to confirm';
  end if;
  usage := public.student_usage(p_student);
  if usage is not null and usage <> '{}'::jsonb then
    raise exception 'This record has results, fees, attendance or other records attached, so it stays deactivated instead of being deleted.';
  end if;

  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, reason_other, kept_student_id, status_from, status_to, done_by, done_by_name)
  values
    (null, v_name, s.admission_number, 'deleted', s.deactivation_reason, s.deactivation_note, s.duplicate_of,
     s.status::text, null, auth.uid(), public.student_log_actor_name());

  delete from public.students where id = p_student;
end;
$$;

revoke all on function public.delete_student(uuid, text) from public, anon;
grant execute on function public.delete_student(uuid, text) to authenticated;

-- Inventory: the school's asset register (issue 11) (see docs/migrations/20261113c_inventory.sql)


create table if not exists public.inventory_sections (
  id uuid primary key default gen_random_uuid(),
  slug text unique,
  name text not null,
  description text,
  sort int not null default 100,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.inventory_catalogue (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.inventory_sections(id) on delete cascade,
  name text not null,
  sort int not null default 100,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (section_id, name)
);

create table if not exists public.inventory_locations (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  kind text not null default 'other'
    check (kind in ('classroom','office','laboratory','ict_room','store','hall','outdoor','other')),
  school_part text not null default 'whole_school' check (school_part in ('primary','college','whole_school')),
  class_id uuid references public.classes(id) on delete set null,
  active boolean not null default true,
  sort int not null default 100,
  created_at timestamptz not null default now()
);

create table if not exists public.inventory_items (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.inventory_sections(id),
  name text not null check (length(trim(name)) > 0),
  school_part text not null default 'whole_school' check (school_part in ('primary','college','whole_school')),
  location_id uuid references public.inventory_locations(id) on delete set null,
  qty_new int not null default 0 check (qty_new >= 0),
  qty_good int not null default 0 check (qty_good >= 0),
  qty_fair int not null default 0 check (qty_fair >= 0),
  qty_damaged int not null default 0 check (qty_damaged >= 0),
  qty_replace int not null default 0 check (qty_replace >= 0),
  quantity int generated always as (qty_new + qty_good + qty_fair + qty_damaged + qty_replace) stored,
  description text,
  photos text[] not null default '{}'::text[] check (coalesce(array_length(photos, 1), 0) <= 6),
  last_checked_on date,
  archived_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
-- Deactivating (archived_at set) needs a reason from the list; Other needs typed text.
alter table public.inventory_items add column if not exists archive_reason text;
alter table public.inventory_items add column if not exists archive_note text;
alter table public.inventory_items drop constraint if exists inventory_items_archive_reason_check;
alter table public.inventory_items add constraint inventory_items_archive_reason_check check (
  (archived_at is null and archive_reason is null and archive_note is null)
  or (archived_at is not null
      and coalesce(archive_reason, '') in ('written_off','lost','stolen','sold','donated','mistake','other')
      and (archive_reason <> 'other' or length(trim(coalesce(archive_note, ''))) > 0))
);

create index if not exists inventory_items_section_idx on public.inventory_items(section_id) where archived_at is null;
create index if not exists inventory_items_location_idx on public.inventory_items(location_id) where archived_at is null;

create table if not exists public.inventory_log (
  id uuid primary key default gen_random_uuid(),
  item_id uuid references public.inventory_items(id) on delete set null,
  item_name text not null,
  action text not null check (action in ('added','changed','archived','restored','deleted')),
  changes jsonb not null default '{}'::jsonb,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);
-- What the row is about: an item, or a change to the set-up lists (sections, usual items, locations).
alter table public.inventory_log add column if not exists subject text not null default 'item';
alter table public.inventory_log drop constraint if exists inventory_log_subject_check;
alter table public.inventory_log add constraint inventory_log_subject_check check (subject in ('item','section','catalogue','location'));
alter table public.inventory_log drop constraint if exists inventory_log_action_check;
alter table public.inventory_log add constraint inventory_log_action_check
  check (action in ('added','changed','archived','restored','deleted','hidden','shown'));

-- The section is kept on each log row so the history can be filtered by section even after an item is deleted.
alter table public.inventory_log add column if not exists section_id uuid references public.inventory_sections(id) on delete set null;
create index if not exists inventory_log_item_idx on public.inventory_log(item_id, created_at desc);
create index if not exists inventory_log_section_idx on public.inventory_log(section_id, created_at desc);
create index if not exists inventory_log_created_idx on public.inventory_log(created_at desc);

-- Access: admins only, as the school asked. The log is written by the trigger only.
alter table public.inventory_sections enable row level security;
alter table public.inventory_catalogue enable row level security;
alter table public.inventory_locations enable row level security;
alter table public.inventory_items enable row level security;
alter table public.inventory_log enable row level security;

-- Admins read, add and change; nobody deletes (deactivate / hide instead).
do $$
declare
  t text;
begin
  foreach t in array array['inventory_sections','inventory_catalogue','inventory_locations','inventory_items'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('drop policy if exists %I on public.%I', t || '_admin_select', t);
    execute format('drop policy if exists %I on public.%I', t || '_admin_insert', t);
    execute format('drop policy if exists %I on public.%I', t || '_admin_update', t);
    execute format('create policy %I on public.%I for select to authenticated using (coalesce(public.is_admin(), false))', t || '_admin_select', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (coalesce(public.is_admin(), false))', t || '_admin_insert', t);
    execute format('create policy %I on public.%I for update to authenticated using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false))', t || '_admin_update', t);
    execute format('revoke delete on public.%I from anon, authenticated', t);
  end loop;
end;
$$;
drop policy if exists inventory_log_admin_read on public.inventory_log;
create policy inventory_log_admin_read on public.inventory_log
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete on public.inventory_log from anon, authenticated;
revoke all on public.inventory_sections, public.inventory_catalogue, public.inventory_locations, public.inventory_items, public.inventory_log from anon;

-- Stamp who changed an item, then log it.
create or replace function public.inventory_items_stamp()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);
  if tg_op = 'INSERT' then
    new.created_by := coalesce(auth.uid(), new.created_by);
  end if;
  return new;
end;
$$;

drop trigger if exists inventory_items_stamp on public.inventory_items;
create trigger inventory_items_stamp
  before insert or update on public.inventory_items
  for each row execute function public.inventory_items_stamp();

create or replace function public.inventory_items_log()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_action text;
  v_changes jsonb := '{}'::jsonb;
  v_old jsonb;
  v_new jsonb;
  k text;
  v_name text;
begin
  v_name := (select coalesce(nullif(trim(full_name), ''), email) from public.profiles where id = auth.uid());
  if tg_op = 'INSERT' then
    insert into public.inventory_log (item_id, item_name, action, changes, done_by, done_by_name, section_id)
    values (new.id, new.name, 'added',
            jsonb_build_object('quantity', new.quantity, 'section_id', new.section_id, 'location_id', new.location_id,
                               'school_part', new.school_part, 'qty_new', new.qty_new, 'qty_good', new.qty_good,
                               'qty_fair', new.qty_fair, 'qty_damaged', new.qty_damaged, 'qty_replace', new.qty_replace),
            auth.uid(), v_name, new.section_id);
    return new;
  end if;
  if tg_op = 'DELETE' then
    -- The item's earlier log rows lose their link (item_id set null), so give them the name and section to keep.
    insert into public.inventory_log (item_id, item_name, action, changes, done_by, done_by_name, section_id)
    values (null, old.name, 'deleted',
            jsonb_build_object('quantity', old.quantity, 'section_id', old.section_id, 'location_id', old.location_id,
                               'school_part', old.school_part, 'qty_new', old.qty_new, 'qty_good', old.qty_good,
                               'qty_fair', old.qty_fair, 'qty_damaged', old.qty_damaged, 'qty_replace', old.qty_replace,
                               'description', old.description),
            auth.uid(), v_name, old.section_id);
    return old;
  end if;

  v_old := to_jsonb(old);
  v_new := to_jsonb(new);
  foreach k in array array['name','section_id','school_part','location_id','qty_new','qty_good','qty_fair','qty_damaged',
                           'qty_replace','description','photos','last_checked_on'] loop
    if v_old -> k is distinct from v_new -> k then
      v_changes := v_changes || jsonb_build_object(k, jsonb_build_object('from', v_old -> k, 'to', v_new -> k));
    end if;
  end loop;

  if old.archived_at is null and new.archived_at is not null then
    v_action := 'archived';
    v_changes := v_changes || jsonb_build_object('reason', new.archive_reason, 'reason_note', new.archive_note);
  elsif old.archived_at is not null and new.archived_at is null then
    v_action := 'restored';
    v_changes := v_changes || jsonb_build_object('reason', old.archive_reason, 'reason_note', old.archive_note);
  elsif v_changes <> '{}'::jsonb then
    v_action := 'changed';
  else
    return new;
  end if;

  insert into public.inventory_log (item_id, item_name, action, changes, done_by, done_by_name, section_id)
  values (new.id, new.name, v_action, v_changes, auth.uid(), v_name, new.section_id);
  return new;
end;
$$;
revoke all on function public.inventory_items_log() from public, anon, authenticated;

drop trigger if exists inventory_items_log on public.inventory_items;
create trigger inventory_items_log
  after insert or update or delete on public.inventory_items
  for each row execute function public.inventory_items_log();

-- Log rows written before the section was recorded get it from their item.
update public.inventory_log l
   set section_id = i.section_id
  from public.inventory_items i
 where l.item_id = i.id and l.section_id is null;

-- Seed the six sections and the school's lists (only once; admins can change them afterwards).
insert into public.inventory_sections (slug, name, description, sort) values
  ('uniforms', 'Uniforms and school wear', 'Regular uniforms, sportswear, Friday wear, special occasion wear and branded items.', 10),
  ('classroom-furniture', 'Classroom furniture', 'Chairs, desks and tables for pupils and teachers.', 20),
  ('classroom-equipment', 'Classroom facilities and equipment', 'Fans, doors, windows, boards, TVs, projectors, toys and teaching materials.', 30),
  ('office', 'Office', 'Office furniture, computers, printers, cabinets, air conditioners and supplies.', 40),
  ('laboratory', 'Laboratory', 'Apparatus, glassware, instruments, chemicals, models, furniture and safety equipment.', 50),
  ('ict', 'Computers and ICT', 'Computers, laptops, monitors, printers, projectors, networking and power backup.', 60)
on conflict (slug) do nothing;

insert into public.inventory_catalogue (section_id, name, sort)
select s.id, x.name, x.sort
from public.inventory_sections s
join (values
  ('uniforms', 'Regular school uniform', 10), ('uniforms', 'Sportswear / sports kit', 20), ('uniforms', 'Friday wear', 30),
  ('uniforms', 'Special occasion uniform', 40), ('uniforms', 'Branded clothing and accessories', 50),
  ('classroom-furniture', 'Pupils'' chairs', 10), ('classroom-furniture', 'Pupils'' desks and tables', 20),
  ('classroom-furniture', 'Teacher''s chair', 30), ('classroom-furniture', 'Teacher''s table', 40),
  ('classroom-equipment', 'Ceiling fan', 10), ('classroom-equipment', 'Standing fan', 20), ('classroom-equipment', 'Door', 30),
  ('classroom-equipment', 'Window', 40), ('classroom-equipment', 'Whiteboard / marker board', 50),
  ('classroom-equipment', 'Television', 60), ('classroom-equipment', 'Projector', 70),
  ('classroom-equipment', 'Toys and instructional materials', 80),
  ('office', 'Office table', 10), ('office', 'Office chair', 20), ('office', 'Computer', 30), ('office', 'Laptop', 40),
  ('office', 'Printer', 50), ('office', 'Photocopier', 60), ('office', 'Filing cabinet', 70), ('office', 'Shelf', 80),
  ('office', 'Air conditioner', 90), ('office', 'Fan', 100), ('office', 'Office electronics and accessories', 110),
  ('laboratory', 'Microscope', 10), ('laboratory', 'Test tubes and glassware', 20), ('laboratory', 'Measuring instruments', 30),
  ('laboratory', 'Chemicals and reagents', 40), ('laboratory', 'Models and specimens', 50),
  ('laboratory', 'Laboratory table', 60), ('laboratory', 'Laboratory stool', 70), ('laboratory', 'Safety equipment', 80),
  ('ict', 'Desktop computer', 10), ('ict', 'Laptop', 20), ('ict', 'Monitor', 30), ('ict', 'Keyboard', 40), ('ict', 'Mouse', 50),
  ('ict', 'Printer', 60), ('ict', 'Projector', 70), ('ict', 'Server / networking equipment', 80),
  ('ict', 'Router / internet device', 90), ('ict', 'UPS / power backup', 100), ('ict', 'ICT accessories', 110)
) as x(slug, name, sort) on x.slug = s.slug
on conflict (section_id, name) do nothing;

insert into public.inventory_locations (name, kind, school_part, class_id, sort)
select c.name, 'classroom', case when c.level::text = 'secondary' then 'college' else 'primary' end, c.id, 10
from public.classes c
where c.active
on conflict (name) do nothing;

insert into public.inventory_locations (name, kind, school_part, sort) values
  ('Head teacher''s office', 'office', 'whole_school', 50),
  ('Admin office', 'office', 'whole_school', 51),
  ('Staff room', 'office', 'whole_school', 52),
  ('Science laboratory', 'laboratory', 'college', 60),
  ('ICT room', 'ict_room', 'whole_school', 70),
  ('Store', 'store', 'whole_school', 80),
  ('Hall', 'hall', 'whole_school', 90)
on conflict (name) do nothing;

-- Sections, usual items and locations: log who added, changed, hid or showed them again. Created after the seed
-- rows above, so the starting lists are not logged as if someone had added them.
create or replace function public.inventory_setup_log()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_subject text := case tg_table_name
    when 'inventory_sections' then 'section'
    when 'inventory_catalogue' then 'catalogue'
    else 'location' end;
  v_section uuid;
  v_action text;
  v_changes jsonb := '{}'::jsonb;
  v_old jsonb;
  v_new jsonb;
  k text;
begin
  v_new := to_jsonb(new);
  v_section := case v_subject when 'section' then new.id when 'catalogue' then (v_new ->> 'section_id')::uuid else null end;
  if tg_op = 'INSERT' then
    v_action := 'added';
    v_changes := jsonb_strip_nulls(jsonb_build_object(
      'kind', v_new -> 'kind', 'school_part', v_new -> 'school_part', 'description', v_new -> 'description'));
  else
    v_old := to_jsonb(old);
    foreach k in array array['name','description','kind','school_part','section_id'] loop
      if v_new ? k and v_old -> k is distinct from v_new -> k then
        v_changes := v_changes || jsonb_build_object(k, jsonb_build_object('from', v_old -> k, 'to', v_new -> k));
      end if;
    end loop;
    if (v_old ->> 'active')::boolean is distinct from (v_new ->> 'active')::boolean then
      v_action := case when (v_new ->> 'active')::boolean then 'shown' else 'hidden' end;
    elsif v_changes <> '{}'::jsonb then
      v_action := 'changed';
    else
      return new;
    end if;
  end if;

  insert into public.inventory_log (item_id, item_name, action, changes, done_by, done_by_name, section_id, subject)
  values (null, new.name, v_action, v_changes, auth.uid(),
          (select coalesce(nullif(trim(full_name), ''), email) from public.profiles where id = auth.uid()),
          v_section, v_subject);
  return new;
end;
$$;
revoke all on function public.inventory_setup_log() from public, anon, authenticated;

drop trigger if exists inventory_sections_log on public.inventory_sections;
create trigger inventory_sections_log after insert or update on public.inventory_sections
  for each row execute function public.inventory_setup_log();
drop trigger if exists inventory_catalogue_log on public.inventory_catalogue;
create trigger inventory_catalogue_log after insert or update on public.inventory_catalogue
  for each row execute function public.inventory_setup_log();
drop trigger if exists inventory_locations_log on public.inventory_locations;
create trigger inventory_locations_log after insert or update on public.inventory_locations
  for each row execute function public.inventory_setup_log();

-- Pictures: private bucket, 2MB per picture, admins only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('inventory-photos', 'inventory-photos', false, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists inventory_photos_select on storage.objects;
create policy inventory_photos_select on storage.objects
  for select to authenticated
  using (bucket_id = 'inventory-photos' and coalesce(public.is_admin(), false));
drop policy if exists inventory_photos_insert on storage.objects;
create policy inventory_photos_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'inventory-photos' and coalesce(public.is_admin(), false));
drop policy if exists inventory_photos_update on storage.objects;
create policy inventory_photos_update on storage.objects
  for update to authenticated
  using (bucket_id = 'inventory-photos' and coalesce(public.is_admin(), false))
  with check (bucket_id = 'inventory-photos' and coalesce(public.is_admin(), false));
drop policy if exists inventory_photos_delete on storage.objects;
create policy inventory_photos_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'inventory-photos' and coalesce(public.is_admin(), false));

-- Class teachers can see their own class assignments (see docs/migrations/20261113d_teacher_class_assignment_rules.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- Teacher class assignments: rules
-- ---------------------------------------------------------------------------------------------------------------

alter table public.teacher_class_assignments enable row level security;

drop policy if exists teacher_class_assignments_admin_all on public.teacher_class_assignments;
create policy teacher_class_assignments_admin_all
  on public.teacher_class_assignments
  for all
  to authenticated
  using (coalesce(public.is_admin(), false))
  with check (coalesce(public.is_admin(), false));

drop policy if exists teacher_class_assignments_teacher_select on public.teacher_class_assignments;
create policy teacher_class_assignments_teacher_select
  on public.teacher_class_assignments
  for select
  to authenticated
  using (teacher_id = auth.uid());

-- Admission numbers and portal accounts (see docs/migrations/20261117_admission_numbers_and_accounts.sql)

-- The comparison form of an admission number: lower case, letters and digits only, leading zeros dropped from
-- each number part. "GRE/2026/007" → "gre20267".
create or replace function public.admission_key(p text)
returns text
language sql
immutable
parallel safe
as $$
  select nullif(
    replace(
      regexp_replace(
        regexp_replace(
          regexp_replace(lower(coalesce(p, '')), '([a-z])([0-9])', '\1 \2', 'g'),
          '[^a-z0-9]+', ' ', 'g'),
        '(^| )0+([0-9])', '\1\2', 'g'),
      ' ', ''),
    '')
$$;

-- The username part of a pupil's sign-in email, built the same way as the website does
-- (admissionNumberToEmail in src/lib/admission-login.ts).
create or replace function public.admission_login_local(p text)
returns text
language sql
immutable
parallel safe
as $$
  select nullif(regexp_replace(lower(trim(coalesce(p, ''))), '[^a-z0-9._-]', '', 'g'), '')
$$;

-- The school's number format. One row.
create table if not exists public.admission_number_settings (
  id boolean primary key default true check (id),
  template text not null default '{PREFIX}/{YYYY}/{N}',
  prefix text not null default 'GRE',
  section_prefixes jsonb not null default '{}'::jsonb,
  digits int not null default 3 check (digits between 1 and 8),
  year_basis text not null default 'session' check (year_basis in ('calendar', 'session')),
  session_start_month int not null default 9 check (session_start_month between 1 and 12),
  auto_assign boolean not null default true,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now(),
  constraint admission_template_has_number check (position('{N}' in template) > 0)
);
insert into public.admission_number_settings (id) values (true) on conflict (id) do nothing;

alter table public.admission_number_settings enable row level security;
drop policy if exists admission_number_settings_staff_read on public.admission_number_settings;
create policy admission_number_settings_staff_read on public.admission_number_settings
  for select to authenticated using (coalesce(public.is_staff(), false));
revoke insert, update, delete on public.admission_number_settings from anon, authenticated;

-- The running number for each "scope" (the number with the running part left out, e.g. "GRE/2026/").
create table if not exists public.admission_number_counters (
  scope text primary key,
  last_value bigint not null default 0,
  updated_at timestamptz not null default now()
);
alter table public.admission_number_counters enable row level security;
drop policy if exists admission_number_counters_admin_read on public.admission_number_counters;
create policy admission_number_counters_admin_read on public.admission_number_counters
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete on public.admission_number_counters from anon, authenticated;

-- Everything done to admission numbers and portal accounts, with who did it.
create table if not exists public.account_log (
  id uuid primary key default gen_random_uuid(),
  action text not null check (action in (
    'number_assigned', 'number_changed', 'number_removed',
    'account_created', 'password_reset', 'account_linked', 'account_unlinked',
    'slips_printed', 'settings_changed', 'duplicate_override',
    'format_change_requested', 'format_change_cancelled', 'format_change_rejected'
  )),
  student_id uuid references public.students(id) on delete set null,
  guardian_id uuid references public.guardians(id) on delete set null,
  user_id uuid,
  subject_name text,
  admission_number text,
  detail text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);
-- Keep the allowed actions in step if an earlier draft of this table exists.
alter table public.account_log drop constraint if exists account_log_action_check;
alter table public.account_log add constraint account_log_action_check check (action in (
  'number_assigned', 'number_changed', 'number_removed',
  'account_created', 'password_reset', 'account_linked', 'account_unlinked',
  'slips_printed', 'settings_changed', 'duplicate_override',
  'format_change_requested', 'format_change_cancelled', 'format_change_rejected'
));
create index if not exists account_log_created_idx on public.account_log(created_at desc);
create index if not exists account_log_student_idx on public.account_log(student_id, created_at desc);
create index if not exists account_log_guardian_idx on public.account_log(guardian_id, created_at desc);
create index if not exists account_log_user_idx on public.account_log(user_id, created_at desc);

alter table public.account_log enable row level security;
drop policy if exists account_log_admin_read on public.account_log;
create policy account_log_admin_read on public.account_log
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete on public.account_log from anon, authenticated;

create or replace function public.account_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select coalesce(nullif(trim(full_name), ''), email) from public.profiles where id = auth.uid()),
    case when auth.uid() is null then 'System' else 'Staff' end)
$$;
revoke all on function public.account_actor_name() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Building and handing out numbers

-- Lagos-time year for numbering ("calendar": 2026 all year; "session": the year the school session started).
create or replace function public.admission_year(p_at timestamptz default now())
returns int
language sql
stable
set search_path = public
as $$
  select case
    when s.year_basis = 'session'
      and extract(month from (p_at at time zone 'Africa/Lagos'))::int < s.session_start_month
      then extract(year from (p_at at time zone 'Africa/Lagos'))::int - 1
    else extract(year from (p_at at time zone 'Africa/Lagos'))::int
  end
  from public.admission_number_settings s
  where s.id
$$;

-- The template filled in except for the running number, which stays as "{N}".
create or replace function public.admission_scope_template(p_level text default null, p_year int default null)
returns text
language plpgsql
stable
set search_path = public
as $$
declare
  s public.admission_number_settings;
  v_year int := coalesce(p_year, public.admission_year());
  v_prefix text;
begin
  select * into s from public.admission_number_settings where id;
  v_prefix := coalesce(nullif(trim(s.section_prefixes ->> coalesce(p_level, '')), ''), s.prefix);
  return replace(replace(replace(s.template, '{PREFIX}', v_prefix), '{YYYY}', v_year::text), '{YY}', lpad((v_year % 100)::text, 2, '0'));
end;
$$;

-- A pattern that finds the running number inside any existing number of this scope, whatever its spacing,
-- separators, case or leading zeros.
create or replace function public.admission_scope_pattern(p_scope_template text)
returns text
language plpgsql
immutable
as $$
declare
  v_parts text[] := string_to_array(lower(p_scope_template), '{n}');
  v_before text := coalesce(v_parts[1], '');
  v_after text := coalesce(v_parts[2], '');
  v_sep constant text := '[^a-z0-9]*';
begin
  -- Only letters and digits are kept from the literal parts, so nothing needs escaping.
  return '^' || v_sep
    || array_to_string(array_remove(regexp_split_to_array(v_before, '[^a-z0-9]+'), ''), v_sep) || v_sep
    || '0*([0-9]+)' || v_sep
    || array_to_string(array_remove(regexp_split_to_array(v_after, '[^a-z0-9]+'), ''), v_sep) || v_sep || '$';
end;
$$;

-- Hands out the next number for a section (or the default prefix). Internal: called by the trigger and the
-- admin functions below. Locks the scope's counter row, so two callers at the same moment get different numbers.
create or replace function public.allocate_admission_number(p_level text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.admission_number_settings;
  v_scope_template text := public.admission_scope_template(p_level);
  v_scope text := replace(v_scope_template, '{N}', '');
  v_pattern text := public.admission_scope_pattern(v_scope_template);
  v_last bigint;
  v_highest bigint;
  v_next bigint;
  v_candidate text;
  v_tries int := 0;
begin
  select * into s from public.admission_number_settings where id;

  insert into public.admission_number_counters (scope, last_value) values (v_scope, 0)
  on conflict (scope) do nothing;
  select last_value into v_last from public.admission_number_counters where scope = v_scope for update;

  -- Start after the highest number already used in this scope (typed by hand, imported, or from before).
  select coalesce(max((regexp_match(lower(trim(st.admission_number)), v_pattern))[1]::bigint), 0)
    into v_highest
  from public.students st
  where st.admission_number is not null
    and lower(trim(st.admission_number)) ~ v_pattern;

  v_next := greatest(v_last, v_highest) + 1;
  loop
    v_candidate := replace(v_scope_template, '{N}', lpad(v_next::text, s.digits, '0'));
    exit when not exists (
      select 1 from public.students st where public.admission_key(st.admission_number) = public.admission_key(v_candidate)
    );
    v_next := v_next + 1;
    v_tries := v_tries + 1;
    if v_tries > 10000 then
      raise exception 'Could not find a free admission number. Check the number format in Settings.';
    end if;
  end loop;

  update public.admission_number_counters set last_value = v_next, updated_at = now() where scope = v_scope;
  return v_candidate;
end;
$$;
revoke all on function public.allocate_admission_number(text) from public, anon, authenticated;

-- What the next number will look like, without using it up (for the forms: "Will be GRE/2026/448").
create or replace function public.preview_admission_number(p_level text default null)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_staff(), false) then
    return null;
  end if;
  return public.preview_admission_number_unchecked(p_level);
end;
$$;
revoke all on function public.preview_admission_number(text) from public, anon;
grant execute on function public.preview_admission_number(text) to authenticated;

create or replace function public.preview_admission_number_unchecked(p_level text default null)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.admission_number_settings;
  v_scope_template text;
  v_pattern text;
  v_last bigint;
  v_highest bigint;
  v_next bigint;
  v_candidate text;
begin
  select * into s from public.admission_number_settings where id;
  v_scope_template := public.admission_scope_template(p_level);
  v_pattern := public.admission_scope_pattern(v_scope_template);
  select last_value into v_last from public.admission_number_counters where scope = replace(v_scope_template, '{N}', '');
  select coalesce(max((regexp_match(lower(trim(st.admission_number)), v_pattern))[1]::bigint), 0) into v_highest
  from public.students st where st.admission_number is not null and lower(trim(st.admission_number)) ~ v_pattern;
  v_next := greatest(coalesce(v_last, 0), v_highest) + 1;
  loop
    v_candidate := replace(v_scope_template, '{N}', lpad(v_next::text, s.digits, '0'));
    exit when not exists (select 1 from public.students st where public.admission_key(st.admission_number) = public.admission_key(v_candidate));
    v_next := v_next + 1;
  end loop;
  return v_candidate;
end;
$$;
revoke all on function public.preview_admission_number_unchecked(text) from public, anon, authenticated;

-- Who already has this number (any spelling)? For the forms, before saving.
create or replace function public.admission_number_owner(p_number text, p_exclude uuid default null)
returns table (student_id uuid, full_name text, admission_number text, status text)
language sql
stable
security definer
set search_path = public
as $$
  select st.id, trim(concat_ws(' ', st.first_name, st.last_name)), st.admission_number, st.status::text
  from public.students st
  where coalesce(public.is_staff(), false)
    and public.admission_key(p_number) is not null
    and public.admission_key(st.admission_number) = public.admission_key(p_number)
    and (p_exclude is null or st.id <> p_exclude)
  limit 1
$$;
revoke all on function public.admission_number_owner(text, uuid) from public, anon;
grant execute on function public.admission_number_owner(text, uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- On every insert or change of a pupil: tidy the number, refuse clashes, give one automatically on enrolment.

create or replace function public.students_admission_number()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_key text;
  v_owner text;
  v_auto boolean;
begin
  -- Tidy: trim, single spaces, capitals. Empty → none.
  new.admission_number := nullif(upper(regexp_replace(trim(coalesce(new.admission_number, '')), '\s+', ' ', 'g')), '');

  if tg_op = 'UPDATE' and new.admission_number is null and old.admission_number is not null
    and exists (select 1 from public.student_user_links l where l.student_id = new.id) then
    raise exception 'This pupil signs in to the portal with their admission number, so it can''t be removed. Give them a different number instead.'
      using errcode = 'check_violation';
  end if;

  select s.auto_assign into v_auto from public.admission_number_settings s where s.id;
  if new.admission_number is null
    and coalesce(v_auto, false)
    and new.status::text in ('enrolled', 'active')
    -- On an update, only when it never had one (a number someone just cleared is not silently replaced).
    and (tg_op = 'INSERT' or old.admission_number is null) then
    new.admission_number := public.allocate_admission_number(new.level::text);
  end if;

  if new.admission_number is not null
    and (tg_op = 'INSERT' or public.admission_key(new.admission_number) is distinct from public.admission_key(old.admission_number)) then
    v_key := public.admission_key(new.admission_number);
    -- Serialise everyone saving the same number, then check: the second one waits and then sees the first.
    perform pg_advisory_xact_lock(hashtext('admission:' || v_key));
    select trim(concat_ws(' ', st.first_name, st.last_name)) || ' (' || st.admission_number || ')' into v_owner
    from public.students st
    where public.admission_key(st.admission_number) = v_key and st.id <> new.id
    limit 1;
    if v_owner is not null then
      raise exception 'Admission number % is already used by %.', new.admission_number, v_owner
        using errcode = 'unique_violation', hint = 'Choose another number, or open that pupil''s record if it is the same child.';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.students_admission_number() from public, anon, authenticated;

-- Fast lookups by the comparison form (the unique version is added at the end when the data allows it).
create index if not exists students_admission_key_idx on public.students (public.admission_key(admission_number));

drop trigger if exists students_admission_number on public.students;
create trigger students_admission_number
  before insert or update of admission_number, status on public.students
  for each row execute function public.students_admission_number();

-- After a number is given or changed: log it, and move the pupil's portal sign-in to the new number.
create or replace function public.students_admission_number_after()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old_local text;
  v_new_local text;
  r record;
  v_new_email text;
begin
  if tg_op = 'UPDATE' and new.admission_number is not distinct from old.admission_number then
    return null;
  end if;
  if tg_op = 'INSERT' and new.admission_number is null then
    return null;
  end if;

  insert into public.account_log (action, student_id, subject_name, admission_number, detail, done_by, done_by_name)
  values (
    case
      when tg_op = 'INSERT' or old.admission_number is null then 'number_assigned'
      when new.admission_number is null then 'number_removed'
      else 'number_changed'
    end,
    new.id,
    trim(concat_ws(' ', new.first_name, new.last_name)),
    new.admission_number,
    case when tg_op = 'UPDATE' and old.admission_number is not null then 'Was ' || old.admission_number end,
    auth.uid(),
    public.account_actor_name()
  );

  if tg_op = 'UPDATE' and old.admission_number is not null and new.admission_number is not null then
    v_old_local := public.admission_login_local(old.admission_number);
    v_new_local := public.admission_login_local(new.admission_number);
    if v_old_local is distinct from v_new_local then
      for r in
        select u.id, u.email
        from public.student_user_links l
        join auth.users u on u.id = l.user_id
        where l.student_id = new.id
          and split_part(lower(u.email), '@', 1) = v_old_local
      loop
        v_new_email := v_new_local || '@' || split_part(lower(r.email), '@', 2);
        if exists (select 1 from auth.users u2 where lower(u2.email) = v_new_email and u2.id <> r.id) then
          raise exception 'Another portal account already signs in as %. Link or remove it on Accounts & passwords first.', v_new_email;
        end if;
        update auth.users set email = v_new_email where id = r.id;
        if to_regclass('auth.identities') is not null then
          execute $q$
            update auth.identities
               set identity_data = jsonb_set(coalesce(identity_data, '{}'::jsonb), '{email}', to_jsonb($1::text))
             where user_id = $2 and provider = 'email'
          $q$ using v_new_email, r.id;
        end if;
        -- profiles.email follows by itself (on_auth_user_email_changed, 20261117b).
      end loop;
    end if;
  end if;
  return null;
end;
$$;
revoke all on function public.students_admission_number_after() from public, anon, authenticated;

drop trigger if exists students_admission_number_after on public.students;
create trigger students_admission_number_after
  after insert or update of admission_number on public.students
  for each row execute function public.students_admission_number_after();

-- ---------------------------------------------------------------------------------------------------------------
-- Admin actions

-- Changing the number format needs the developers' approval (the school's rule, Nov 2026). Admins can only ASK:
-- request_admission_format_change() records what they want and why. A developer approves or rejects it from the
-- Supabase SQL editor (which only developers can open), e.g.
--   select public.approve_admission_format_change('<request id>', 'Developer name', 'Checked with the bursar');
--   select public.reject_admission_format_change('<request id>', 'Developer name', 'Would clash with old numbers');
-- Those two can't be called from the website at all (no grants), only by the database owner.

create table if not exists public.admission_format_requests (
  id uuid primary key default gen_random_uuid(),
  template text not null check (position('{N}' in template) > 0),
  prefix text not null default '',
  section_prefixes jsonb not null default '{}'::jsonb,
  digits int not null check (digits between 1 and 8),
  year_basis text not null check (year_basis in ('calendar', 'session')),
  session_start_month int not null check (session_start_month between 1 and 12),
  auto_assign boolean not null,
  reason text not null check (length(trim(reason)) >= 5),
  -- What the format was when asked, so the developer sees the change, not just the new value.
  current_summary text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid references auth.users(id) on delete set null,
  requested_by_name text,
  requested_at timestamptz not null default now(),
  decided_by_name text,
  decision_note text,
  decided_at timestamptz,
  constraint admission_format_requests_decided check ((status = 'pending') = (decided_at is null))
);
-- At most one request waiting at a time.
create unique index if not exists admission_format_requests_one_pending
  on public.admission_format_requests ((true)) where status = 'pending';
create index if not exists admission_format_requests_requested_idx on public.admission_format_requests(requested_at desc);

alter table public.admission_format_requests enable row level security;
drop policy if exists admission_format_requests_admin_read on public.admission_format_requests;
create policy admission_format_requests_admin_read on public.admission_format_requests
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete on public.admission_format_requests from anon, authenticated;

create or replace function public.admission_format_summary(
  p_template text, p_prefix text, p_digits int, p_year_basis text, p_auto boolean
)
returns text
language sql
immutable
as $$
  select p_template || ' · prefix ' || coalesce(nullif(p_prefix, ''), '(none)') || ' · ' || p_digits || ' digits · '
    || case p_year_basis when 'session' then 'session start year' else 'calendar year' end
    || case when p_auto then ' · numbers given automatically' else ' · numbers typed in by hand' end
$$;

-- Admins: ask the developers for a new format. Replaces any request still waiting.
create or replace function public.request_admission_format_change(
  p_template text,
  p_prefix text,
  p_section_prefixes jsonb,
  p_digits int,
  p_year_basis text,
  p_session_start_month int,
  p_auto_assign boolean,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.admission_number_settings;
  v_id uuid;
  v_template text := trim(coalesce(p_template, ''));
  v_prefix text := upper(trim(coalesce(p_prefix, '')));
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can ask for a change to the admission number format.';
  end if;
  if position('{N}' in v_template) = 0 then
    raise exception 'The format must include {N} for the running number.';
  end if;
  if v_prefix = '' and position('{PREFIX}' in v_template) > 0 then
    raise exception 'Enter the school prefix (for example GRE).';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Say why the format should change, so the developers can check it.';
  end if;
  select * into s from public.admission_number_settings where id;
  if v_template = s.template and v_prefix = s.prefix and coalesce(p_section_prefixes, '{}'::jsonb) = s.section_prefixes
     and p_digits = s.digits and p_year_basis = s.year_basis and coalesce(p_session_start_month, 9) = s.session_start_month
     and coalesce(p_auto_assign, true) = s.auto_assign then
    raise exception 'That is already the format. Nothing to ask for.';
  end if;

  update public.admission_format_requests
     set status = 'cancelled', decided_at = now(), decided_by_name = public.account_actor_name(),
         decision_note = 'Replaced by a newer request'
   where status = 'pending';

  insert into public.admission_format_requests
    (template, prefix, section_prefixes, digits, year_basis, session_start_month, auto_assign, reason,
     current_summary, requested_by, requested_by_name)
  values
    (v_template, v_prefix, coalesce(p_section_prefixes, '{}'::jsonb), p_digits, p_year_basis, coalesce(p_session_start_month, 9),
     coalesce(p_auto_assign, true), trim(p_reason),
     public.admission_format_summary(s.template, s.prefix, s.digits, s.year_basis, s.auto_assign),
     auth.uid(), public.account_actor_name())
  returning id into v_id;

  insert into public.account_log (action, detail, done_by, done_by_name)
  values ('format_change_requested',
    'Asked for ' || public.admission_format_summary(v_template, v_prefix, p_digits, p_year_basis, coalesce(p_auto_assign, true)) || '. Reason: ' || left(trim(p_reason), 300),
    auth.uid(), public.account_actor_name());
  return v_id;
end;
$$;
revoke all on function public.request_admission_format_change(text, text, jsonb, int, text, int, boolean, text) from public, anon;
grant execute on function public.request_admission_format_change(text, text, jsonb, int, text, int, boolean, text) to authenticated;

-- Admins: withdraw their waiting request.
create or replace function public.cancel_admission_format_request(p_request uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can do this.';
  end if;
  update public.admission_format_requests
     set status = 'cancelled', decided_at = now(), decided_by_name = public.account_actor_name(), decision_note = 'Withdrawn by the school'
   where id = p_request and status = 'pending';
  if not found then
    raise exception 'That request is no longer waiting.';
  end if;
  insert into public.account_log (action, detail, done_by, done_by_name)
  values ('format_change_cancelled', 'Request withdrawn', auth.uid(), public.account_actor_name());
end;
$$;
revoke all on function public.cancel_admission_format_request(uuid) from public, anon;
grant execute on function public.cancel_admission_format_request(uuid) to authenticated;

-- Developers only (SQL editor). Applies the request and logs it with the developer's name.
create or replace function public.approve_admission_format_change(p_request uuid, p_developer text, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.admission_format_requests;
  v_before text;
  v_after text;
begin
  if auth.uid() is not null then
    raise exception 'Only the developers can approve a format change, from the database itself.';
  end if;
  if length(trim(coalesce(p_developer, ''))) < 2 then
    raise exception 'Give your name as the developer approving it.';
  end if;
  select * into r from public.admission_format_requests where id = p_request for update;
  if r.id is null or r.status <> 'pending' then
    raise exception 'That request is not waiting for a decision.';
  end if;

  select public.admission_format_summary(template, prefix, digits, year_basis, auto_assign) into v_before
  from public.admission_number_settings where id;
  update public.admission_number_settings set
    template = r.template, prefix = r.prefix, section_prefixes = r.section_prefixes, digits = r.digits,
    year_basis = r.year_basis, session_start_month = r.session_start_month, auto_assign = r.auto_assign,
    updated_by = r.requested_by, updated_at = now()
  where id;
  select public.admission_format_summary(template, prefix, digits, year_basis, auto_assign) into v_after
  from public.admission_number_settings where id;

  update public.admission_format_requests
     set status = 'approved', decided_at = now(), decided_by_name = trim(p_developer) || ' (developer)', decision_note = nullif(trim(coalesce(p_note, '')), '')
   where id = r.id;
  insert into public.account_log (action, detail, done_by, done_by_name)
  values ('settings_changed', 'Was: ' || v_before || '. Now: ' || v_after || '. Asked by ' || coalesce(r.requested_by_name, 'an admin'),
          null, trim(p_developer) || ' (developer)');
  return 'Approved. New numbers will look like ' || public.preview_admission_number_unchecked(null);
end;
$$;
revoke all on function public.approve_admission_format_change(uuid, text, text) from public, anon, authenticated, service_role;

create or replace function public.reject_admission_format_change(p_request uuid, p_developer text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null then
    raise exception 'Only the developers can decide on a format change, from the database itself.';
  end if;
  if length(trim(coalesce(p_note, ''))) < 5 then
    raise exception 'Say why, so the school knows what to do next.';
  end if;
  update public.admission_format_requests
     set status = 'rejected', decided_at = now(), decided_by_name = trim(coalesce(p_developer, 'Developer')) || ' (developer)', decision_note = trim(p_note)
   where id = p_request and status = 'pending';
  if not found then
    raise exception 'That request is not waiting for a decision.';
  end if;
  insert into public.account_log (action, detail, done_by, done_by_name)
  values ('format_change_rejected', 'Not approved: ' || trim(p_note), null, trim(coalesce(p_developer, 'Developer')) || ' (developer)');
end;
$$;
revoke all on function public.reject_admission_format_change(uuid, text, text) from public, anon, authenticated, service_role;

-- Give numbers to on-roll pupils who have none (all of them, or the ones listed), oldest record first.
create or replace function public.assign_missing_admission_numbers(p_students uuid[] default null)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  v_count int := 0;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can give admission numbers.';
  end if;
  for r in
    select st.id, st.level::text as level
    from public.students st
    where st.admission_number is null
      and st.status::text in ('applied', 'enrolled', 'active')
      and (p_students is null or st.id = any (p_students))
    order by st.created_at, st.last_name, st.first_name
  loop
    update public.students set admission_number = public.allocate_admission_number(r.level) where id = r.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;
revoke all on function public.assign_missing_admission_numbers(uuid[]) from public, anon;
grant execute on function public.assign_missing_admission_numbers(uuid[]) to authenticated;

-- Written by the website after it creates an account or resets a password (it does those with the service key,
-- which can't say who the admin was). Admins only; the admin is taken from the session, not from the caller.
create or replace function public.log_account_action(
  p_action text,
  p_student uuid default null,
  p_guardian uuid default null,
  p_user uuid default null,
  p_detail text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
  v_adm text;
begin
  -- Admins log account changes; any staff member who adds a pupil despite a likely duplicate logs that choice.
  if not (coalesce(public.is_admin(), false)
          or (p_action = 'duplicate_override' and coalesce(public.is_staff(), false))) then
    raise exception 'Only admins can do this.';
  end if;
  if p_action not in ('account_created', 'password_reset', 'account_linked', 'account_unlinked', 'slips_printed', 'duplicate_override') then
    raise exception 'Unknown action %', p_action;
  end if;
  if p_student is not null then
    select trim(concat_ws(' ', first_name, last_name)), admission_number into v_name, v_adm from public.students where id = p_student;
  elsif p_guardian is not null then
    select full_name into v_name from public.guardians where id = p_guardian;
  end if;
  insert into public.account_log (action, student_id, guardian_id, user_id, subject_name, admission_number, detail, done_by, done_by_name)
  values (p_action, p_student, p_guardian, p_user, v_name, v_adm, left(p_detail, 500), auth.uid(), public.account_actor_name());
end;
$$;
revoke all on function public.log_account_action(text, uuid, uuid, uuid, text) from public, anon;
grant execute on function public.log_account_action(text, uuid, uuid, uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Likely duplicates: check before adding a pupil.

create or replace function public.name_key(p text)
returns text
language sql
immutable
parallel safe
as $$
  select regexp_replace(lower(coalesce(p, '')), '[^a-z]', '', 'g')
$$;

create or replace function public.phone_key(p text)
returns text
language sql
immutable
parallel safe
as $$
  -- Last 10 digits, so +234 803…, 234803… and 0803… match.
  select nullif(right(regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g'), 10), '')
$$;

-- The duplicate check looks parents up by their cleaned-up phone and email, and pupils by name and birthday.
create index if not exists guardians_phone_key_idx on public.guardians (public.phone_key(phone));
create index if not exists guardians_email_lower_idx on public.guardians (lower(trim(email)));
create index if not exists students_name_key_idx on public.students (public.name_key(last_name), public.name_key(first_name));
create index if not exists students_first_name_key_idx on public.students (public.name_key(first_name));
create index if not exists students_dob_idx on public.students (date_of_birth) where date_of_birth is not null;

create or replace function public.find_possible_duplicates(
  p_first text,
  p_last text,
  p_dob date default null,
  p_phones text[] default null,
  p_emails text[] default null,
  p_exclude uuid default null
)
returns table (
  student_id uuid,
  full_name text,
  admission_number text,
  class_name text,
  status text,
  date_of_birth date,
  reasons text[],
  strength int
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_first text := public.name_key(p_first);
  v_last text := public.name_key(p_last);
  v_phones text[] := array(select distinct public.phone_key(x) from unnest(coalesce(p_phones, '{}')) x where public.phone_key(x) is not null and length(public.phone_key(x)) >= 7);
  v_emails text[] := array(select distinct lower(trim(x)) from unnest(coalesce(p_emails, '{}')) x where position('@' in coalesce(x, '')) > 1);
begin
  if not coalesce(public.is_staff(), false) then
    return;
  end if;
  return query
  -- Candidates first, through indexes (name, surname swapped, birthday, parent phone/email); then score them.
  with ids as (
    select st.id from public.students st where public.name_key(st.last_name) in (v_last, v_first)
    union
    select st.id from public.students st where v_first <> '' and public.name_key(st.first_name) = v_first
    union
    select st.id from public.students st where p_dob is not null and st.date_of_birth = p_dob
    union
    select sg.student_id
    from public.guardians g join public.student_guardians sg on sg.guardian_id = g.id
    where public.phone_key(g.phone) = any (v_phones) or lower(trim(g.email)) = any (v_emails)
  ),
  cand as (
    select
      st.id,
      trim(concat_ws(' ', st.first_name, st.middle_name, st.last_name)) as nm,
      st.admission_number as adm,
      c.name as cls,
      st.status::text as stat,
      st.date_of_birth as dob,
      public.name_key(st.first_name) as f,
      public.name_key(st.last_name) as l,
      public.name_key(st.middle_name) as m,
      exists (
        select 1 from public.student_guardians sg join public.guardians g on g.id = sg.guardian_id
        where sg.student_id = st.id and public.phone_key(g.phone) = any (v_phones)
      ) as phone_hit,
      exists (
        select 1 from public.student_guardians sg join public.guardians g on g.id = sg.guardian_id
        where sg.student_id = st.id and lower(trim(g.email)) = any (v_emails)
      ) as email_hit
    from public.students st
    left join public.classes c on c.id = st.class_id
    where st.id in (select ids.id from ids)
      and (p_exclude is null or st.id <> p_exclude)
  ),
  scored as (
    select cand.*,
      ((f = v_first and l = v_last) or (f = v_last and l = v_first)) as same_name,
      (v_first <> '' and v_last <> '' and (
        (l = v_last and (left(f, 3) = left(v_first, 3) or m = v_first or f = (select public.name_key(split_part(p_first, ' ', 1)))))
        or (f = v_first and left(l, 4) = left(v_last, 4))
      )) as similar_name,
      (p_dob is not null and dob = p_dob) as same_dob
    from cand
  )
  select s.id, s.nm, s.adm, s.cls, s.stat, s.dob,
    array_remove(array[
      case when s.same_name and s.same_dob then 'Same name and date of birth' end,
      case when s.same_name and not s.same_dob then 'Same name' end,
      case when not s.same_name and s.similar_name then 'Similar name' end,
      case when not s.same_name and s.same_dob and s.l = v_last then 'Same surname and date of birth' end,
      case when s.phone_hit then 'Same parent phone number' end,
      case when s.email_hit then 'Same parent email' end
    ], null),
    (case when s.same_name and s.same_dob then 100 else 0 end)
      + (case when s.same_name then 50 when s.similar_name then 25 else 0 end)
      + (case when s.same_dob and s.l = v_last then 20 else 0 end)
      + (case when s.phone_hit then 15 else 0 end)
      + (case when s.email_hit then 15 else 0 end)
  from scored s
  where (v_first <> '' or v_last <> '')
    and (s.same_name or s.similar_name or (s.same_dob and s.l = v_last)
         -- A shared parent phone/email alone is usually a brother or sister, so only show it with some name match.
         or ((s.phone_hit or s.email_hit) and (s.f = v_first or s.same_dob)))
  order by 8 desc, 2
  limit 8;
end;
$$;
revoke all on function public.find_possible_duplicates(text, text, date, text[], text[], uuid) from public, anon;
grant execute on function public.find_possible_duplicates(text, text, date, text[], text[], uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- The Accounts page (admins only). These read sign-in times, which only the database can see.

create or replace function public.admin_pupil_accounts()
returns table (
  student_id uuid,
  first_name text,
  last_name text,
  admission_number text,
  class_id uuid,
  class_name text,
  level text,
  status text,
  user_id uuid,
  login_email text,
  last_sign_in_at timestamptz,
  account_created_at timestamptz,
  account_count int,
  login_matches_number boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select st.id, st.first_name, st.last_name, st.admission_number, st.class_id, c.name, st.level::text, st.status::text,
    a.user_id, a.email, a.last_sign_in_at, a.created_at, coalesce(a.n, 0),
    case when a.user_id is null then null else split_part(lower(a.email), '@', 1) = public.admission_login_local(st.admission_number) end
  from public.students st
  left join public.classes c on c.id = st.class_id
  left join lateral (
    select l.user_id, u.email, u.last_sign_in_at, u.created_at, count(*) over () ::int as n
    from public.student_user_links l join auth.users u on u.id = l.user_id
    where l.student_id = st.id
    order by u.last_sign_in_at desc nulls last
    limit 1
  ) a on true
  where coalesce(public.is_admin(), false)
$$;
revoke all on function public.admin_pupil_accounts() from public, anon;
grant execute on function public.admin_pupil_accounts() to authenticated;

create or replace function public.admin_parent_accounts()
returns table (
  guardian_id uuid,
  full_name text,
  email text,
  phone text,
  children text,
  child_ids uuid[],
  user_id uuid,
  login_email text,
  last_sign_in_at timestamptz,
  account_created_at timestamptz,
  account_count int
)
language sql
stable
security definer
set search_path = public
as $$
  select g.id, g.full_name, g.email, g.phone,
    (select string_agg(trim(concat_ws(' ', st.first_name, st.last_name)), ', ' order by st.first_name)
       from public.student_guardians sg join public.students st on st.id = sg.student_id
      where sg.guardian_id = g.id and st.status::text <> 'inactive'),
    (select array_agg(sg.student_id) from public.student_guardians sg where sg.guardian_id = g.id),
    a.user_id, a.email, a.last_sign_in_at, a.created_at, coalesce(a.n, 0)
  from public.guardians g
  left join lateral (
    select l.user_id, u.email, u.last_sign_in_at, u.created_at, count(*) over () ::int as n
    from public.guardian_user_links l join auth.users u on u.id = l.user_id
    where l.guardian_id = g.id
    order by u.last_sign_in_at desc nulls last
    limit 1
  ) a on true
  where coalesce(public.is_admin(), false)
$$;
revoke all on function public.admin_parent_accounts() from public, anon;
grant execute on function public.admin_parent_accounts() to authenticated;

-- Parent and pupil accounts that aren't linked to anyone.
create or replace function public.admin_unlinked_accounts()
returns table (user_id uuid, email text, role text, full_name text, created_at timestamptz, last_sign_in_at timestamptz)
language sql
stable
security definer
set search_path = public
as $$
  select u.id, u.email, p.role::text, p.full_name, u.created_at, u.last_sign_in_at
  from auth.users u
  left join public.profiles p on p.id = u.id
  where coalesce(public.is_admin(), false)
    and coalesce(p.role::text, 'parent') in ('parent', 'student')
    and not exists (select 1 from public.student_user_links l where l.user_id = u.id)
    and not exists (select 1 from public.guardian_user_links l where l.user_id = u.id)
  order by u.created_at desc
$$;
revoke all on function public.admin_unlinked_accounts() from public, anon;
grant execute on function public.admin_unlinked_accounts() to authenticated;

-- Pupils who share a number today (from before this rule). Shown on Accounts until fixed.
create or replace function public.admission_number_clashes()
returns table (admission_key text, students jsonb)
language sql
stable
security definer
set search_path = public
as $$
  select public.admission_key(st.admission_number),
    jsonb_agg(jsonb_build_object('id', st.id, 'name', trim(concat_ws(' ', st.first_name, st.last_name)),
      'admission_number', st.admission_number, 'status', st.status::text) order by st.created_at)
  from public.students st
  where coalesce(public.is_admin(), false) and st.admission_number is not null
  group by 1
  having count(*) > 1
$$;
revoke all on function public.admission_number_clashes() from public, anon;
grant execute on function public.admission_number_clashes() to authenticated;

-- The strict rule in the database. Switched on only when no two pupils share a number already (otherwise the
-- whole file would fail); fix the clashes on Accounts & passwords and run this file again.
do $$
begin
  if not exists (
    select 1 from public.students where admission_number is not null
    group by public.admission_key(admission_number) having count(*) > 1
  ) then
    execute 'create unique index if not exists students_admission_key_unique on public.students (public.admission_key(admission_number)) where admission_number is not null';
  else
    raise notice 'Some pupils share an admission number. Fix them on People → Accounts & passwords, then run this file again.';
  end if;
end;
$$;

-- Single source of truth fixes (see docs/migrations/20261117b_single_source_fixes.sql)

-- 1. Section follows the class (classes.level is the source of truth).
-- Named with "00" so it runs before the other BEFORE triggers on students (they run in name order): the admission
-- number is then built from the right section.
create or replace function public.students_level_follows_class()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_level public.school_level;
begin
  if new.class_id is not null then
    select c.level into v_level from public.classes c where c.id = new.class_id;
    if v_level is not null then
      new.level := v_level;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.students_level_follows_class() from public, anon, authenticated;

drop trigger if exists students_00_level_follows_class on public.students;
create trigger students_00_level_follows_class
  before insert or update of class_id, level on public.students
  for each row execute function public.students_level_follows_class();

create or replace function public.classes_level_to_students()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.students set level = new.level where class_id = new.id and level is distinct from new.level;
  return null;
end;
$$;
revoke all on function public.classes_level_to_students() from public, anon, authenticated;

drop trigger if exists classes_level_to_students on public.classes;
create trigger classes_level_to_students
  after update of level on public.classes
  for each row when (new.level is distinct from old.level)
  execute function public.classes_level_to_students();

do $$
declare
  n int;
begin
  update public.students s set level = c.level
  from public.classes c
  where c.id = s.class_id and s.level is distinct from c.level;
  get diagnostics n = row_count;
  raise notice 'Pupils whose section was corrected to match their class: %', n;
end;
$$;

-- 2. Profile email follows the sign-in email (auth.users.email is the source of truth).
create or replace function public.profiles_guard_role()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  trusted boolean := coalesce(public.role_change_trusted_caller(), false);
  actor uuid := auth.uid();
  actor_role public.app_role;
  old_role public.app_role;
  problem text;
begin
  -- Keeping the sign-in email copy in step (sync_profile_email, 20261117b): only profiles.email may change, and the
  -- flag can only be set inside that security definer function.
  if tg_op = 'UPDATE'
     and coalesce(current_setting('app.profile_email_sync', true), '') = 'on'
     and (to_jsonb(new) - 'email' - 'updated_at') = (to_jsonb(old) - 'email' - 'updated_at') then
    return new;
  end if;

  if tg_op = 'DELETE' then
    old_role := old.role;
  elsif tg_op = 'UPDATE' then
    old_role := old.role;
  else
    old_role := null;
  end if;

  if not trusted then
    select p.role into actor_role from public.profiles p where p.id = actor;

    if tg_op = 'UPDATE' then
      -- People who are not admins may only edit their own name and photo.
      if actor_role is null or actor_role not in ('super_admin', 'admin') then
        if new.id is distinct from old.id
           or new.email is distinct from old.email
           or new.created_at is distinct from old.created_at then
          raise exception 'You can only change your own name and photo.' using errcode = '42501';
        end if;
      end if;
      problem := public.role_change_problem(actor, actor_role, old.id, old.role, new.role);
    elsif tg_op = 'INSERT' then
      -- New accounts start as parents. Anything else is a role change from parent.
      problem := public.role_change_problem(actor, actor_role, new.id, 'parent', new.role);
    else
      -- Removing someone's profile takes their role away.
      if old.role in ('super_admin', 'admin') or actor = old.id then
        problem := public.role_change_problem(actor, actor_role, old.id, old.role, 'parent');
      end if;
    end if;

    if problem is not null then
      raise exception '%', problem using errcode = '42501';
    end if;
  end if;

  -- The school must always keep at least one super admin.
  if old_role = 'super_admin' and (tg_op = 'DELETE' or new.role is distinct from 'super_admin') then
    perform pg_advisory_xact_lock(hashtext('greenfield_last_super_admin'));
    if not exists (select 1 from public.profiles p where p.role = 'super_admin' and p.id <> old.id) then
      raise exception 'This is the last super admin. Make someone else a super admin first.' using errcode = '42501';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

create or replace function public.sync_profile_email()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform set_config('app.profile_email_sync', 'on', true);
  update public.profiles set email = new.email where id = new.id and email is distinct from new.email;
  perform set_config('app.profile_email_sync', 'off', true);
  return null;
end;
$$;
revoke all on function public.sync_profile_email() from public, anon, authenticated;

drop trigger if exists on_auth_user_email_changed on auth.users;
create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (new.email is distinct from old.email)
  execute function public.sync_profile_email();

-- Bring existing profiles into line, one at a time so a single clash can't stop the rest.
do $$
declare
  r record;
  fixed int := 0;
  skipped int := 0;
begin
  perform set_config('app.profile_email_sync', 'on', true);
  for r in
    select p.id, u.email from public.profiles p join auth.users u on u.id = p.id
    where p.email is distinct from u.email
  loop
    begin
      update public.profiles set email = r.email where id = r.id;
      fixed := fixed + 1;
    exception when unique_violation then
      skipped := skipped + 1;
    end;
  end loop;
  perform set_config('app.profile_email_sync', 'off', true);
  raise notice 'Profile emails corrected: %, left as they were because another profile has that email: %', fixed, skipped;
end;
$$;

-- Permanent deletion of pupil records: developers only (see docs/migrations/20261118_developer_only_pupil_delete.sql)

-- The deactivation log records the new steps too.
alter table public.student_status_log drop constraint if exists student_status_log_action_check;
alter table public.student_status_log add constraint student_status_log_action_check
  check (action in ('deactivated', 'reactivated', 'deleted', 'delete_requested', 'delete_request_withdrawn', 'delete_rejected'));

create table if not exists public.student_delete_requests (
  id uuid primary key default gen_random_uuid(),
  -- Cleared when the record is deleted; the name and number below keep the request readable.
  student_id uuid references public.students(id) on delete set null,
  student_name text not null,
  admission_number text,
  deactivation_reason text,
  reason text not null check (length(trim(reason)) >= 5),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  requested_by uuid references auth.users(id) on delete set null,
  requested_by_name text,
  requested_at timestamptz not null default now(),
  decided_by_name text,
  decision_note text,
  decided_at timestamptz,
  constraint student_delete_requests_decided check ((status = 'pending') = (decided_at is null))
);
-- One waiting request per pupil.
create unique index if not exists student_delete_requests_one_pending
  on public.student_delete_requests (student_id) where status = 'pending';
create index if not exists student_delete_requests_requested_idx on public.student_delete_requests (requested_at desc);

alter table public.student_delete_requests enable row level security;
drop policy if exists student_delete_requests_admin_read on public.student_delete_requests;
create policy student_delete_requests_admin_read on public.student_delete_requests
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete on public.student_delete_requests from anon, authenticated;

-- What is attached to a pupil record, by table. One copy of the counting and the skip list, used by the admin screen
-- (student_usage, admins only) and by the developer's approval (which runs with no signed-in user, so the admin check
-- in student_usage would return nothing and let anything through).
-- Skipped: links and history that don't make a record "in use": parents, sign-in links, notifications, the
-- deactivation log, the account log (keeps its own name snapshot) and delete requests.
create or replace function public.student_usage_unchecked(p_student uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r record;
  n bigint;
  out jsonb := '{}'::jsonb;
begin
  for r in
    select c.conrelid::regclass::text as tbl, a.attname as col
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f'
      and c.confrelid = 'public.students'::regclass
      and array_length(c.conkey, 1) = 1
      and c.conrelid <> 'public.students'::regclass
  loop
    if replace(r.tbl, 'public.', '') in ('student_guardians', 'student_user_links', 'student_status_log', 'notifications',
                                         'account_log', 'student_delete_requests') then
      continue;
    end if;
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_student;
    if n > 0 then
      out := out || jsonb_build_object(replace(r.tbl, 'public.', ''), coalesce((out ->> replace(r.tbl, 'public.', ''))::bigint, 0) + n);
    end if;
  end loop;
  return out;
end;
$$;
revoke all on function public.student_usage_unchecked(uuid) from public, anon, authenticated;

create or replace function public.student_usage(p_student uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    return null;
  end if;
  return public.student_usage_unchecked(p_student);
end;
$$;
revoke all on function public.student_usage(uuid) from public, anon;
grant execute on function public.student_usage(uuid) to authenticated;

-- Why a record can't be deleted, or NULL when it can. Shared by the request and the approval (checked again then,
-- because something may have been attached in between).
create or replace function public.student_delete_problem(p_student uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s record;
  usage jsonb;
begin
  select * into s from public.students where id = p_student;
  if not found then
    return 'This pupil record no longer exists.';
  end if;
  if s.status::text <> 'inactive' or coalesce(s.deactivation_reason, '') not in ('duplicate', 'test_record') then
    return 'Only records deactivated as a duplicate or a test record can be deleted. Deactivate it first.';
  end if;
  usage := public.student_usage_unchecked(p_student);
  if usage <> '{}'::jsonb then
    return 'This record has results, fees, attendance or other records attached, so it stays deactivated instead of being deleted.';
  end if;
  return null;
end;
$$;
revoke all on function public.student_delete_problem(uuid) from public, anon, authenticated;

-- Admins: ask the developers to delete a record.
create or replace function public.request_student_delete(p_student uuid, p_confirm_name text, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  s record;
  v_name text;
  v_problem text;
  v_id uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can ask for a pupil record to be deleted.';
  end if;
  v_problem := public.student_delete_problem(p_student);
  if v_problem is not null then
    raise exception '%', v_problem;
  end if;
  select * into s from public.students where id = p_student;
  v_name := trim(concat_ws(' ', s.first_name, s.last_name));
  if lower(regexp_replace(trim(coalesce(p_confirm_name, '')), '\s+', ' ', 'g')) <> lower(regexp_replace(v_name, '\s+', ' ', 'g')) then
    raise exception 'Type the pupil''s name exactly as shown to confirm.';
  end if;
  if length(trim(coalesce(p_reason, ''))) < 5 then
    raise exception 'Say why it should be deleted, so the developers can check.';
  end if;
  if exists (select 1 from public.student_delete_requests where student_id = p_student and status = 'pending') then
    raise exception 'The developers have already been asked to delete this record.';
  end if;

  insert into public.student_delete_requests
    (student_id, student_name, admission_number, deactivation_reason, reason, requested_by, requested_by_name)
  values
    (p_student, v_name, s.admission_number, s.deactivation_reason, trim(p_reason), auth.uid(), public.student_log_actor_name())
  returning id into v_id;

  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, reason_other, status_from, status_to, done_by, done_by_name)
  values
    (p_student, v_name, s.admission_number, 'delete_requested', s.deactivation_reason, left(trim(p_reason), 500),
     s.status::text, s.status::text, auth.uid(), public.student_log_actor_name());
  return v_id;
end;
$$;
revoke all on function public.request_student_delete(uuid, text, text) from public, anon;
grant execute on function public.request_student_delete(uuid, text, text) to authenticated;

-- Admins: withdraw a waiting request.
create or replace function public.withdraw_student_delete_request(p_request uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.student_delete_requests;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can do this.';
  end if;
  update public.student_delete_requests
     set status = 'withdrawn', decided_at = now(), decided_by_name = public.student_log_actor_name(), decision_note = 'Withdrawn by the school'
   where id = p_request and status = 'pending'
  returning * into r;
  if r.id is null then
    raise exception 'That request is no longer waiting.';
  end if;
  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, done_by, done_by_name)
  values
    (r.student_id, r.student_name, r.admission_number, 'delete_request_withdrawn', r.deactivation_reason, auth.uid(), public.student_log_actor_name());
end;
$$;
revoke all on function public.withdraw_student_delete_request(uuid) from public, anon;
grant execute on function public.withdraw_student_delete_request(uuid) to authenticated;

-- Developers only (SQL editor): delete the record. No grants; refuses any signed-in caller.
create or replace function public.approve_student_delete(p_request uuid, p_developer text, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.student_delete_requests;
  s record;
  v_problem text;
  v_dev text := trim(coalesce(p_developer, ''));
begin
  if auth.uid() is not null then
    raise exception 'Only the developers can permanently delete a pupil record, from the database itself.';
  end if;
  if length(v_dev) < 2 then
    raise exception 'Give your name as the developer approving it.';
  end if;
  select * into r from public.student_delete_requests where id = p_request for update;
  if r.id is null or r.status <> 'pending' then
    raise exception 'That request is not waiting for a decision.';
  end if;
  select * into s from public.students where id = r.student_id for update;
  v_problem := public.student_delete_problem(r.student_id);
  if v_problem is not null then
    raise exception 'Not deleted: %', v_problem;
  end if;

  update public.student_delete_requests
     set status = 'approved', decided_at = now(), decided_by_name = v_dev || ' (developer)', decision_note = nullif(trim(coalesce(p_note, '')), '')
   where id = r.id;

  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, reason_other, kept_student_id, status_from, status_to, done_by, done_by_name)
  values
    (null, r.student_name, s.admission_number, 'deleted', s.deactivation_reason,
     'Asked by ' || coalesce(r.requested_by_name, 'an admin') || ': ' || r.reason, s.duplicate_of,
     s.status::text, null, null, v_dev || ' (developer)');

  delete from public.students where id = r.student_id;
  return 'Deleted ' || r.student_name || coalesce(' (' || s.admission_number || ')', '') || '.';
end;
$$;
revoke all on function public.approve_student_delete(uuid, text, text) from public, anon, authenticated, service_role;

create or replace function public.reject_student_delete(p_request uuid, p_developer text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.student_delete_requests;
  v_dev text := trim(coalesce(p_developer, 'Developer'));
begin
  if auth.uid() is not null then
    raise exception 'Only the developers can decide on deleting a pupil record, from the database itself.';
  end if;
  if length(trim(coalesce(p_note, ''))) < 5 then
    raise exception 'Say why, so the school knows what to do next.';
  end if;
  update public.student_delete_requests
     set status = 'rejected', decided_at = now(), decided_by_name = v_dev || ' (developer)', decision_note = trim(p_note)
   where id = p_request and status = 'pending'
  returning * into r;
  if r.id is null then
    raise exception 'That request is not waiting for a decision.';
  end if;
  insert into public.student_status_log
    (student_id, student_name, admission_number, action, reason, reason_other, done_by, done_by_name)
  values
    (r.student_id, r.student_name, r.admission_number, 'delete_rejected', r.deactivation_reason, trim(p_note), null, v_dev || ' (developer)');
end;
$$;
revoke all on function public.reject_student_delete(uuid, text, text) from public, anon, authenticated, service_role;

-- The old direct delete is switched off for the website. It stays defined so anything still calling it gets a clear
-- message instead of "function not found".
create or replace function public.delete_student(p_student uuid, p_confirm_name text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  raise exception 'Only the developers can permanently delete a pupil record. Use "Ask the developers to delete" on the pupil''s page.';
end;
$$;
revoke all on function public.delete_student(uuid, text) from public, anon;
grant execute on function public.delete_student(uuid, text) to authenticated;

-- Pupil class history, term by term (see docs/migrations/20261118b_pupil_class_history.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.student_class_terms (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  -- Null only if the class is later deleted; class_name / class_level still say which class it was.
  class_id uuid references public.classes(id) on delete set null,
  class_name text not null,
  class_level text,
  source text not null check (source in ('records','term start','class change','new pupil','class merge','admin')),
  note text,
  set_by uuid references auth.users(id) on delete set null,
  set_by_name text,
  set_at timestamptz not null default now(),
  unique (student_id, academic_term_id)
);

create index if not exists student_class_terms_term_class_idx on public.student_class_terms(academic_term_id, class_id);
create index if not exists student_class_terms_class_idx on public.student_class_terms(class_id);

create table if not exists public.student_class_term_log (
  id bigint generated always as identity primary key,
  -- No foreign key on purpose: the log outlives a deleted pupil record (the name is kept below).
  student_id uuid,
  student_name text,
  academic_term_id uuid references public.academic_terms(id) on delete cascade,
  term_name text,
  from_class_id uuid,
  from_class_name text,
  to_class_id uuid,
  to_class_name text,
  source text not null,
  note text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  done_at timestamptz not null default now()
);

create index if not exists student_class_term_log_student_idx on public.student_class_term_log(student_id, done_at desc);
create index if not exists student_class_term_log_done_at_idx on public.student_class_term_log(done_at desc);

create table if not exists public.student_class_term_conflicts (
  id uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.students(id) on delete cascade,
  academic_term_id uuid not null references public.academic_terms(id) on delete cascade,
  -- [{class_id, class_name, class_level, scores, welfare, attendance, comments, published, current}]
  candidates jsonb not null default '[]'::jsonb,
  -- The class written meanwhile (current term only: the pupil's class now), or null when nothing was written.
  provisional_class_id uuid references public.classes(id) on delete set null,
  status text not null default 'open' check (status in ('open','resolved')),
  found_at timestamptz not null default now(),
  resolved_class_id uuid references public.classes(id) on delete set null,
  resolved_by uuid references auth.users(id) on delete set null,
  resolved_by_name text,
  resolved_at timestamptz,
  unique (student_id, academic_term_id)
);

create index if not exists student_class_term_conflicts_open_idx on public.student_class_term_conflicts(status, academic_term_id);

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Helpers
-- ---------------------------------------------------------------------------------------------------------------

-- The term the school is in: the active term (of the active year first), else the term whose dates cover today.
create or replace function public.current_academic_term_id()
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select t.id
       from public.academic_terms t
       join public.academic_years y on y.id = t.academic_year_id
      where t.is_active
      order by y.is_active desc, t.starts_on desc nulls last, t.created_at desc
      limit 1),
    (select t.id
       from public.academic_terms t
      where t.starts_on is not null and t.ends_on is not null
        and (now() at time zone 'Africa/Lagos')::date between t.starts_on and t.ends_on
      order by t.starts_on desc
      limit 1)
  );
$$;

revoke all on function public.current_academic_term_id() from public, anon;
grant execute on function public.current_academic_term_id() to authenticated;

-- A term is over once its end date has passed (Lagos time).
create or replace function public.academic_term_ended(p_term uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select t.ends_on < (now() at time zone 'Africa/Lagos')::date from public.academic_terms t where t.id = p_term),
    false);
$$;

revoke all on function public.academic_term_ended(uuid) from public, anon, authenticated;

-- A class's term is closed (its pupils for that term are settled) when the term has ended or the class's term
-- results are published. Always a definite true/false.
create or replace function public.class_term_closed(p_term uuid, p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.academic_term_ended(p_term), false)
    or (p_class is not null and exists (
          select 1 from public.result_publications p
          where p.scope = 'term_results' and p.class_id = p_class and p.academic_term_id = p_term));
$$;

revoke all on function public.class_term_closed(uuid, uuid) from public, anon, authenticated;

-- Writes one pupil's class for one term and logs the change. Internal: the triggers and the admin function call it.
create or replace function public.write_student_class_term(
  p_student uuid,
  p_term uuid,
  p_class uuid,
  p_source text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  cur record;
  c record;
  v_actor text := coalesce(public.student_log_actor_name(), 'System');
begin
  select * into cur from public.student_class_terms where student_id = p_student and academic_term_id = p_term for update;

  if p_class is null then
    if found then
      delete from public.student_class_terms where id = cur.id;
      insert into public.student_class_term_log
        (student_id, student_name, academic_term_id, term_name, from_class_id, from_class_name, to_class_id, to_class_name, source, note, done_by, done_by_name)
      select p_student, trim(concat_ws(' ', s.first_name, s.last_name)), p_term, (select name from public.academic_terms where id = p_term),
             cur.class_id, cur.class_name, null, null, p_source, p_note, auth.uid(), v_actor
      from public.students s where s.id = p_student;
    end if;
    return;
  end if;

  select id, name, level::text as level into c from public.classes where id = p_class;
  if not found then
    raise exception 'That class no longer exists';
  end if;

  if cur.id is not null and cur.class_id is not distinct from p_class then
    return; -- nothing changes
  end if;

  if cur.id is null then
    insert into public.student_class_terms (student_id, academic_term_id, class_id, class_name, class_level, source, note, set_by, set_by_name)
    values (p_student, p_term, p_class, c.name, c.level, p_source, p_note, auth.uid(), v_actor);
  else
    update public.student_class_terms
       set class_id = p_class, class_name = c.name, class_level = c.level, source = p_source, note = p_note,
           set_by = auth.uid(), set_by_name = v_actor, set_at = now()
     where id = cur.id;
  end if;

  insert into public.student_class_term_log
    (student_id, student_name, academic_term_id, term_name, from_class_id, from_class_name, to_class_id, to_class_name, source, note, done_by, done_by_name)
  select p_student, trim(concat_ws(' ', s.first_name, s.last_name)), p_term, (select name from public.academic_terms where id = p_term),
         cur.class_id, cur.class_name, p_class, c.name, p_source, p_note, auth.uid(), v_actor
  from public.students s where s.id = p_student;
end;
$$;

revoke all on function public.write_student_class_term(uuid, uuid, uuid, text, text) from public, anon, authenticated;

-- Gives every pupil on roll who has a class a row for the term (their class now). Never changes existing rows.
create or replace function public.snapshot_class_term(p_term uuid, p_source text default 'term start')
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  n int;
  v_actor text := coalesce(public.student_log_actor_name(), 'System');
begin
  if p_term is null then
    return 0;
  end if;
  with ins as (
    insert into public.student_class_terms (student_id, academic_term_id, class_id, class_name, class_level, source, set_by, set_by_name)
    select s.id, p_term, s.class_id, c.name, c.level::text, p_source, auth.uid(), v_actor
    from public.students s
    join public.classes c on c.id = s.class_id
    where s.status::text not in ('graduated','withdrawn','transferred','inactive')
    on conflict (student_id, academic_term_id) do nothing
    returning student_id, class_id, class_name
  ), logged as (
    insert into public.student_class_term_log
      (student_id, student_name, academic_term_id, term_name, to_class_id, to_class_name, source, done_by, done_by_name)
    select ins.student_id, trim(concat_ws(' ', s.first_name, s.last_name)), p_term, (select name from public.academic_terms where id = p_term),
           ins.class_id, ins.class_name, p_source, auth.uid(), v_actor
    from ins join public.students s on s.id = ins.student_id
    returning 1
  )
  select count(*) into n from logged;
  return n;
end;
$$;

revoke all on function public.snapshot_class_term(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Keeping it in step
-- ---------------------------------------------------------------------------------------------------------------

-- A pupil's class changes (or a pupil is added with a class): the current term follows, unless closed.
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

  v_source := coalesce(nullif(current_setting('app.class_history_source', true), ''),
                       case when tg_op = 'INSERT' then 'new pupil' else 'class change' end);

  select * into cur from public.student_class_terms where student_id = new.id and academic_term_id = t;

  -- A closed term keeps the class the pupil was in (or doesn't take a new pupil in). Log it so admins can see why.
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

  -- First class change of a term nobody has recorded yet: record everyone first, so the term is complete.
  if new.class_id is not null and not exists (select 1 from public.student_class_terms where academic_term_id = t) then
    perform public.snapshot_class_term(t, 'term start');
  end if;

  perform public.write_student_class_term(new.id, t, new.class_id, v_source, null);
  return new;
end;
$$;

revoke all on function public.students_class_history() from public, anon, authenticated;

drop trigger if exists students_class_history on public.students;
create trigger students_class_history
  after insert or update of class_id on public.students
  for each row execute function public.students_class_history();

-- A term is made active: everyone on roll gets a row for it with their class now (if the term hasn't ended).
create or replace function public.academic_terms_class_history()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.is_active and (tg_op = 'INSERT' or not coalesce(old.is_active, false))
     and new.id = public.current_academic_term_id()
     and not coalesce(public.academic_term_ended(new.id), false) then
    perform public.snapshot_class_term(new.id, 'term start');
  end if;
  return new;
end;
$$;

revoke all on function public.academic_terms_class_history() from public, anon, authenticated;

drop trigger if exists academic_terms_class_history on public.academic_terms;
create trigger academic_terms_class_history
  after insert or update of is_active on public.academic_terms
  for each row execute function public.academic_terms_class_history();

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Fixing a term by hand (admins)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.set_student_class_for_term(p_student uuid, p_term uuid, p_class uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change a pupil''s class for a term';
  end if;
  if p_student is null or not exists (select 1 from public.students where id = p_student) then
    raise exception 'This pupil record no longer exists';
  end if;
  if p_term is null or not exists (select 1 from public.academic_terms where id = p_term) then
    raise exception 'Choose a term';
  end if;
  if p_class is null then
    raise exception 'Choose a class';
  end if;

  perform public.write_student_class_term(p_student, p_term, p_class, 'admin', v_note);

  update public.student_class_term_conflicts
     set status = 'resolved', resolved_class_id = p_class, resolved_by = auth.uid(),
         resolved_by_name = coalesce(public.student_log_actor_name(), 'Admin'), resolved_at = now()
   where student_id = p_student and academic_term_id = p_term and status = 'open';
end;
$$;

revoke all on function public.set_student_class_for_term(uuid, uuid, uuid, text) from public, anon;
grant execute on function public.set_student_class_for_term(uuid, uuid, uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Reading: the pupils of a class in a term
-- ---------------------------------------------------------------------------------------------------------------

-- Staff who may see the class get every pupil who was in it that term (including pupils since moved up, so last
-- term's report cards are right). Parents and pupils get only their own child / themselves, as on students.
-- A term with no history at all yet (e.g. a term that hasn't started) falls back to the class's pupils now.
create or replace function public.class_members_in_term(p_class uuid, p_term uuid)
returns table (
  id uuid,
  first_name text,
  middle_name text,
  last_name text,
  admission_number text,
  sex text,
  date_of_birth date,
  passport_photo_url text,
  profile_photo_url text,
  status text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_staff boolean := coalesce(auth.role(), '') = 'service_role'
    or coalesce(public.staff_can_class(p_class), false)
    or coalesce(public.teacher_has_class_or_subject(p_class), false);
begin
  if p_class is null or p_term is null then
    return;
  end if;
  if exists (select 1 from public.student_class_terms x where x.academic_term_id = p_term) then
    return query
      select s.id, s.first_name, s.middle_name, s.last_name, s.admission_number, s.sex, s.date_of_birth,
             s.passport_photo_url, s.profile_photo_url, s.status::text
      from public.student_class_terms h
      join public.students s on s.id = h.student_id
      where h.academic_term_id = p_term and h.class_id = p_class
        and s.status::text <> 'inactive'
        and (v_staff or coalesce(public.portal_sees_student(s.id), false))
      order by s.last_name, s.first_name, s.id;
  else
    return query
      select s.id, s.first_name, s.middle_name, s.last_name, s.admission_number, s.sex, s.date_of_birth,
             s.passport_photo_url, s.profile_photo_url, s.status::text
      from public.students s
      where s.class_id = p_class
        and s.status::text <> 'inactive'
        and (v_staff or coalesce(public.portal_sees_student(s.id), false))
      order by s.last_name, s.first_name, s.id;
  end if;
end;
$$;

revoke all on function public.class_members_in_term(uuid, uuid) from public, anon;
grant execute on function public.class_members_in_term(uuid, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Who can see what (nobody writes directly)
-- ---------------------------------------------------------------------------------------------------------------

alter table public.student_class_terms enable row level security;
alter table public.student_class_term_log enable row level security;
alter table public.student_class_term_conflicts enable row level security;

create or replace function public.can_see_class_history(p_student uuid, p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() is distinct from 'teacher')
    or (p_class is not null and public.current_role() = 'teacher' and coalesce(public.teacher_has_class_or_subject(p_class), false))
    or (coalesce(public.portal_sees_student(p_student), false)
        and exists (select 1 from public.students s where s.id = p_student and s.status::text <> 'inactive'));
$$;

revoke all on function public.can_see_class_history(uuid, uuid) from public, anon;
grant execute on function public.can_see_class_history(uuid, uuid) to authenticated;

drop policy if exists student_class_terms_select on public.student_class_terms;
create policy student_class_terms_select
  on public.student_class_terms
  for select
  to authenticated
  using (public.can_see_class_history(student_id, class_id));

drop policy if exists student_class_term_log_admin_read on public.student_class_term_log;
create policy student_class_term_log_admin_read
  on public.student_class_term_log
  for select
  to authenticated
  using (coalesce(public.is_admin(), false));

drop policy if exists student_class_term_conflicts_admin_read on public.student_class_term_conflicts;
create policy student_class_term_conflicts_admin_read
  on public.student_class_term_conflicts
  for select
  to authenticated
  using (coalesce(public.is_admin(), false));

revoke insert, update, delete on public.student_class_terms from anon, authenticated;
revoke insert, update, delete on public.student_class_term_log from anon, authenticated;
revoke insert, update, delete on public.student_class_term_conflicts from anon, authenticated;
revoke all on public.student_class_terms, public.student_class_term_log, public.student_class_term_conflicts from anon;

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Pupil records: a test or duplicate record's own class history doesn't stop it being deleted
-- ---------------------------------------------------------------------------------------------------------------

-- Same as 20261118_developer_only_pupil_delete.sql (the one skip list), plus the two class-history tables: they are
-- deleted with the record, and the change log keeps the name. student_usage (admins) and the developer's approval
-- both call this; don't redefine student_usage or delete_student here.
create or replace function public.student_usage_unchecked(p_student uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r record;
  n bigint;
  out jsonb := '{}'::jsonb;
begin
  for r in
    select c.conrelid::regclass::text as tbl, a.attname as col
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f'
      and c.confrelid = 'public.students'::regclass
      and array_length(c.conkey, 1) = 1
      and c.conrelid <> 'public.students'::regclass
  loop
    if replace(r.tbl, 'public.', '') in ('student_guardians', 'student_user_links', 'student_status_log', 'notifications',
                                         'account_log', 'student_delete_requests',
                                         'student_class_terms', 'student_class_term_conflicts') then
      continue;
    end if;
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_student;
    if n > 0 then
      out := out || jsonb_build_object(replace(r.tbl, 'public.', ''), coalesce((out ->> replace(r.tbl, 'public.', ''))::bigint, 0) + n);
    end if;
  end loop;
  return out;
end;
$$;

revoke all on function public.student_usage_unchecked(uuid) from public, anon, authenticated;


-- ---------------------------------------------------------------------------------------------------------------
-- 8. Merging two classes moves the removed class's history onto the class kept
-- ---------------------------------------------------------------------------------------------------------------

-- Same as 20261022_term_reports.sql, plus the two class-history steps marked below.
create or replace function public.merge_classes(p_source uuid, p_target uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target_level public.school_level;
  src_assessment record;
  match_id uuid;
  moved_students int := 0;
  moved_assessments int := 0;
  combined_assessments int := 0;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can merge classes';
  end if;
  if p_source is null or p_target is null or p_source = p_target then
    raise exception 'Choose two different classes to merge';
  end if;
  -- Moves results without changing any score, so locked (final/published) sheets may be moved. Every move is still
  -- recorded in result_audit_log (20261023_result_audit.sql).
  perform set_config('app.result_lock_bypass', 'on', true);
  -- Pupils' class history follows (20261118b_pupil_class_history.sql); the trigger records it as a class merge.
  perform set_config('app.class_history_source', 'class merge', true);
  if not exists (select 1 from public.classes where id = p_source) then
    raise exception 'The class to remove no longer exists';
  end if;
  select level into target_level from public.classes where id = p_target;
  if target_level is null then
    raise exception 'The class to keep no longer exists';
  end if;

  if exists (
    select 1
    from public.fee_schedules s
    join public.fee_schedules t
      on t.class_id = p_target
     and t.academic_year_id = s.academic_year_id
     and t.academic_term_id is not distinct from s.academic_term_id
    where s.class_id = p_source
  ) then
    raise exception 'Both classes have a fee schedule for the same year and term. Delete or fix the duplicate fee schedule first, then merge.';
  end if;

  update public.students set class_id = p_target, level = target_level where class_id = p_source;
  get diagnostics moved_students = row_count;

  update public.fee_schedules set class_id = p_target where class_id = p_source;

  for src_assessment in
    select * from public.academic_assessments where class_id = p_source
  loop
    select a.id into match_id
    from public.academic_assessments a
    where a.class_id = p_target
      and a.subject_id is not distinct from src_assessment.subject_id
      and a.academic_year_id is not distinct from src_assessment.academic_year_id
      and a.academic_term_id is not distinct from src_assessment.academic_term_id
      and a.on_result_sheet = src_assessment.on_result_sheet
      -- Sheet columns match by name (several columns can be of the same kind); older assessments by type.
      and case
        when src_assessment.on_result_sheet then lower(coalesce(a.title, '')) = lower(coalesce(src_assessment.title, ''))
        else a.assessment_type = src_assessment.assessment_type
      end
    order by a.created_at
    limit 1;

    if match_id is null then
      update public.academic_assessments set class_id = p_target where id = src_assessment.id;
      moved_assessments := moved_assessments + 1;
    else
      insert into public.academic_assessment_scores (assessment_id, student_id, score, remarks, graded_by)
      select match_id, sc.student_id, sc.score, sc.remarks, sc.graded_by
      from public.academic_assessment_scores sc
      where sc.assessment_id = src_assessment.id
      on conflict (assessment_id, student_id) do nothing;

      delete from public.academic_assessments where id = src_assessment.id;
      combined_assessments := combined_assessments + 1;
    end if;
  end loop;

  update public.student_attendance set class_id = p_target where class_id = p_source;
  update public.exam_test_sessions set class_id = p_target where class_id = p_source;

  update public.result_publications p
  set class_id = p_target
  where p.class_id = p_source
    and not exists (
      select 1
      from public.result_publications t
      where t.class_id = p_target
        and t.scope = p.scope
        and t.academic_year_id is not distinct from p.academic_year_id
        and t.academic_term_id is not distinct from p.academic_term_id
        and t.level is not distinct from p.level
    );
  delete from public.result_publications where class_id = p_source;

  insert into public.class_subjects (class_id, subject_id)
  select p_target, cs.subject_id from public.class_subjects cs where cs.class_id = p_source
  on conflict do nothing;

  insert into public.teacher_class_assignments (teacher_id, class_id, active)
  select tca.teacher_id, p_target, tca.active from public.teacher_class_assignments tca where tca.class_id = p_source
  on conflict (teacher_id, class_id) do update
    set active = public.teacher_class_assignments.active or excluded.active;

  insert into public.teacher_subject_assignments (teacher_id, class_id, subject_id, active)
  select tsa.teacher_id, p_target, tsa.subject_id, tsa.active
  from public.teacher_subject_assignments tsa
  where tsa.class_id = p_source
  on conflict (teacher_id, class_id, subject_id) do update
    set active = public.teacher_subject_assignments.active or excluded.active;

  update public.welfare_ratings set class_id = p_target where class_id = p_source;
  update public.report_card_comments set class_id = p_target where class_id = p_source;
  update public.result_layouts l
  set class_id = p_target
  where l.class_id = p_source
    and not exists (
      select 1 from public.result_layouts t
      where t.class_id = p_target
        and t.subject_id is not distinct from l.subject_id
        and t.level is not distinct from l.level
    );

  update public.classes t
  set active = t.active or s.active
  from public.classes s
  where t.id = p_target and s.id = p_source;

  -- Class history: the removed class's terms now belong to the class kept (logged).
  insert into public.student_class_term_log
    (student_id, student_name, academic_term_id, term_name, from_class_id, from_class_name, to_class_id, to_class_name, source, done_by, done_by_name)
  select h.student_id, trim(concat_ws(' ', s.first_name, s.last_name)), h.academic_term_id, t.name,
         h.class_id, h.class_name, k.id, k.name, 'class merge', auth.uid(), coalesce(public.student_log_actor_name(), 'System')
  from public.student_class_terms h
  join public.students s on s.id = h.student_id
  join public.academic_terms t on t.id = h.academic_term_id
  join public.classes k on k.id = p_target
  where h.class_id = p_source;
  update public.student_class_terms h
     set class_id = p_target, class_name = k.name, class_level = k.level::text, source = 'class merge', set_by = auth.uid(),
         set_by_name = coalesce(public.student_log_actor_name(), 'System'), set_at = now()
    from public.classes k
   where k.id = p_target and h.class_id = p_source;
  perform set_config('app.class_history_source', '', true);

  delete from public.classes where id = p_source;

  return jsonb_build_object(
    'moved_students', moved_students,
    'moved_assessments', moved_assessments,
    'combined_assessments', combined_assessments
  );
end;
$$;

revoke all on function public.merge_classes(uuid, uuid) from public, anon;
grant execute on function public.merge_classes(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 9. Filling in the history from the records already kept
-- ---------------------------------------------------------------------------------------------------------------

-- For each pupil and term, every class the records put them in. One class → that's the row. Two or more → listed
-- for an admin (no row for a past term; for the current term the class now is written meanwhile and still listed).
-- Never changes a row that already exists. Returns what it did.
create or replace function public.backfill_student_class_terms()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  t_now uuid := public.current_academic_term_id();
  v_rows int := 0;
  v_conflicts int := 0;
begin
  with evidence as (
    -- Scores on result sheets and other assessments
    select sc.student_id, a.academic_term_id as term_id, a.class_id, 'scores'::text as kind, count(*)::int as n
    from public.academic_assessment_scores sc
    join public.academic_assessments a on a.id = sc.assessment_id
    where a.class_id is not null and a.academic_term_id is not null
    group by 1, 2, 3
    union all
    select w.student_id, w.academic_term_id, w.class_id, 'welfare', count(*)::int
    from public.welfare_ratings w
    where w.class_id is not null
    group by 1, 2, 3
    union all
    -- Registers: the term on the row, or the term whose dates cover the day
    select r.student_id, r.term_id, r.class_id, 'attendance', count(*)::int
    from (
      select sa.student_id, sa.class_id,
             coalesce(sa.academic_term_id, (
               select t.id from public.academic_terms t
               where t.starts_on is not null and t.ends_on is not null and sa.date between t.starts_on and t.ends_on
               order by t.starts_on desc limit 1)) as term_id
      from public.student_attendance sa
      where sa.class_id is not null
    ) r
    where r.term_id is not null
    group by 1, 2, 3
    union all
    select rc.student_id, rc.academic_term_id, rc.class_id, 'comments', count(*)::int
    from public.report_card_comments rc
    where rc.class_id is not null
    group by 1, 2, 3
    union all
    -- Published report cards (the saved copy lists every pupil on it)
    select (p.elem ->> 'id')::uuid, p.academic_term_id, p.class_id, 'published', 1
    from (
      select pr.academic_term_id, pr.class_id, jsonb_array_elements(pr.pupils) as elem
      from public.published_results pr
      where pr.class_id is not null and jsonb_typeof(pr.pupils) = 'array'
    ) p
    where (p.elem ->> 'id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    union all
    -- The class now, for the current term while it is open for that class
    select s.id, t_now, s.class_id, 'current', 1
    from public.students s
    where t_now is not null and s.class_id is not null
      and s.status::text not in ('graduated','withdrawn','transferred','inactive')
      and not public.class_term_closed(t_now, s.class_id)
  ),
  valid as (
    select e.*
    from evidence e
    join public.students s on s.id = e.student_id
    join public.classes c on c.id = e.class_id
    join public.academic_terms t on t.id = e.term_id
  ),
  per_class as (
    select v.student_id, v.term_id, v.class_id,
           coalesce(sum(v.n) filter (where v.kind = 'scores'), 0) as scores,
           coalesce(sum(v.n) filter (where v.kind = 'welfare'), 0) as welfare,
           coalesce(sum(v.n) filter (where v.kind = 'attendance'), 0) as attendance,
           coalesce(sum(v.n) filter (where v.kind = 'comments'), 0) as comments,
           bool_or(v.kind = 'published') as published,
           bool_or(v.kind = 'current') as current
    from valid v
    group by 1, 2, 3
  ),
  per_term as (
    select pc.student_id, pc.term_id,
           count(*) as n_classes,
           (array_agg(pc.class_id))[1] as only_class,
           (array_agg(pc.class_id) filter (where pc.current))[1] as current_class,
           jsonb_agg(jsonb_build_object(
             'class_id', pc.class_id, 'class_name', c.name, 'class_level', c.level::text,
             'scores', pc.scores, 'welfare', pc.welfare, 'attendance', pc.attendance, 'comments', pc.comments,
             'published', pc.published, 'current', pc.current) order by c.level, c.name) as candidates
    from per_class pc
    join public.classes c on c.id = pc.class_id
    group by 1, 2
  ),
  missing as (
    select pt.*
    from per_term pt
    where not exists (select 1 from public.student_class_terms h where h.student_id = pt.student_id and h.academic_term_id = pt.term_id)
  ),
  ins_rows as (
    insert into public.student_class_terms (student_id, academic_term_id, class_id, class_name, class_level, source, note, set_by_name)
    select m.student_id, m.term_id, k.id, k.name, k.level::text, 'records',
           case when m.n_classes > 1 then 'Records show more than one class this term; this is the class now. Check Pupils → Class history.' end,
           'Filled in from records'
    from missing m
    join public.classes k on k.id = case when m.n_classes = 1 then m.only_class else m.current_class end
    on conflict (student_id, academic_term_id) do nothing
    returning 1
  ),
  ins_conflicts as (
    insert into public.student_class_term_conflicts (student_id, academic_term_id, candidates, provisional_class_id)
    select m.student_id, m.term_id, m.candidates, m.current_class
    from missing m
    where m.n_classes > 1
    on conflict (student_id, academic_term_id) do nothing
    returning 1
  )
  select (select count(*) from ins_rows), (select count(*) from ins_conflicts) into v_rows, v_conflicts;

  return jsonb_build_object('rows_added', v_rows, 'conflicts_listed', v_conflicts, 'current_term', t_now);
end;
$$;

revoke all on function public.backfill_student_class_terms() from public, anon, authenticated;

-- Run it now (safe to repeat: only fills what is missing).
select public.backfill_student_class_terms();

-- Spending requests and admins-only expense records (see docs/migrations/20261119_spending_requests.sql; schedule in 20261119b_spending_schedule.sql)

-- Settings (one row). Amounts in naira.
create table if not exists public.spending_settings (
  id smallint primary key default 1 check (id = 1),
  second_approval_above numeric(12,2) not null default 250000 check (second_approval_above > 0),
  approver_may_pay_up_to numeric(12,2) not null default 50000 check (approver_may_pay_up_to >= 0),
  account_within_days smallint not null default 3 check (account_within_days between 1 and 30),
  no_receipt_max numeric(12,2) not null default 5000 check (no_receipt_max >= 0),
  split_check_amount numeric(12,2) not null default 50000 check (split_check_amount > 0),
  low_balance_alert numeric(12,2) check (low_balance_alert is null or low_balance_alert >= 0),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.spending_settings (id) values (1) on conflict (id) do nothing;

-- Who may approve (up to an amount) and who may pay out. One row per person; removing = limit null and pay off.
create table if not exists public.spending_permissions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  approve_up_to numeric(12,2) check (approve_up_to is null or approve_up_to > 0),
  can_pay_out boolean not null default false,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists public.spending_permission_log (
  id bigint generated always as identity primary key,
  subject text not null check (subject in ('permission', 'settings')),
  user_id uuid,
  user_name text,
  changes jsonb not null,
  note text,
  done_by uuid,
  done_by_name text,
  done_at timestamptz not null default now()
);
create index if not exists spending_permission_log_at_idx on public.spending_permission_log (done_at desc);

-- Bank details of staff (to pay them) and suppliers. A change = a new row; the old one is deactivated.
create table if not exists public.spending_payees (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('staff', 'supplier')),
  user_id uuid references auth.users(id) on delete set null,
  name text not null check (btrim(name) <> '' and length(name) <= 120),
  bank_name text not null check (btrim(bank_name) <> '' and length(bank_name) <= 80),
  bank_code text check (bank_code is null or bank_code ~ '^[0-9A-Za-z]{2,12}$'),
  account_number text not null check (account_number ~ '^[0-9]{10}$'),
  account_name text check (account_name is null or length(account_name) <= 120),
  account_checked_at timestamptz,
  paystack_recipient_code text,
  active boolean not null default true,
  replaced_by uuid references public.spending_payees(id) on delete set null,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  deactivated_at timestamptz,
  check (kind <> 'staff' or user_id is not null)
);
create unique index if not exists spending_payees_one_staff_idx on public.spending_payees (user_id) where kind = 'staff' and active;
create unique index if not exists spending_payees_supplier_account_idx
  on public.spending_payees (coalesce(bank_code, lower(bank_name)), account_number) where kind = 'supplier' and active;
create unique index if not exists spending_payees_supplier_name_idx
  on public.spending_payees (lower(btrim(name))) where kind = 'supplier' and active;

create table if not exists public.spending_counters (
  year int primary key,
  last_no int not null default 0
);

create table if not exists public.spending_requests (
  id uuid primary key default gen_random_uuid(),
  request_no text not null unique,
  kind text not null check (kind in ('advance', 'supplier', 'reimburse')),
  status text not null default 'submitted'
    check (status in ('submitted', 'sent_back', 'approved', 'declined', 'cancelled', 'paying', 'paid', 'checking', 'closed')),
  requester_id uuid not null references auth.users(id) on delete restrict,
  requester_name text,
  category_id uuid not null references public.expense_categories(id) on delete restrict,
  purpose text not null check (btrim(purpose) <> '' and length(purpose) <= 500),
  amount numeric(12,2) not null check (amount > 0 and amount <= 100000000),
  needed_by date,
  -- What the approver saw (snapshot of the payee row, on purpose).
  payee_id uuid not null references public.spending_payees(id) on delete restrict,
  payee_name text not null,
  bank_name text not null,
  bank_code text,
  account_number text not null,
  account_name text,
  flags text[] not null default '{}',
  approvals_needed smallint not null default 1 check (approvals_needed in (1, 2)),
  -- Paying out
  pay_method text check (pay_method is null or pay_method in ('paystack', 'bank_app', 'cash', 'pos')),
  pay_reference text,
  pay_slip_path text,
  paid_at timestamptz,
  paid_by uuid references auth.users(id) on delete set null,
  paid_by_name text,
  charge numeric(12,2) not null default 0 check (charge >= 0),
  due_by date,
  paystack_reference text unique,
  paystack_attempt int not null default 0,
  paystack_transfer_code text,
  paystack_status text,
  paystack_message text,
  paying_by uuid references auth.users(id) on delete set null,
  -- Accounting for an advance
  change_returned numeric(12,2) check (change_returned is null or change_returned >= 0),
  accounted_at timestamptz,
  closed_at timestamptz,
  closed_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists spending_requests_status_idx on public.spending_requests (status, submitted_at);
create index if not exists spending_requests_requester_idx on public.spending_requests (requester_id, created_at desc);
create index if not exists spending_requests_category_idx on public.spending_requests (category_id, created_at);

create table if not exists public.spending_approvals (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.spending_requests(id) on delete restrict,
  approver_id uuid not null references auth.users(id) on delete restrict,
  approver_name text,
  limit_at numeric(12,2) not null,
  approved_at timestamptz not null default now(),
  withdrawn_at timestamptz
);
create unique index if not exists spending_approvals_once_idx on public.spending_approvals (request_id, approver_id) where withdrawn_at is null;

create table if not exists public.spending_receipts (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references public.spending_requests(id) on delete restrict,
  stage text not null check (stage in ('request', 'accounting')),
  file_path text check (file_path is null or file_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|png|webp|pdf)$'),
  file_hash text check (file_hash is null or file_hash ~ '^[0-9a-f]{64}$'),
  amount numeric(12,2) not null check (amount > 0),
  vendor text not null check (btrim(vendor) <> '' and length(vendor) <= 120),
  spent_on date not null,
  category_id uuid references public.expense_categories(id) on delete restrict,
  no_receipt_reason text check (no_receipt_reason is null or no_receipt_reason in ('no_receipt_given', 'transport_fare', 'receipt_lost', 'other')),
  seller_phone text check (seller_phone is null or length(seller_phone) <= 20),
  note text check (note is null or length(note) <= 300),
  added_by uuid references auth.users(id) on delete set null,
  added_by_name text,
  added_at timestamptz not null default now(),
  removed_at timestamptz,
  removed_by uuid references auth.users(id) on delete set null,
  remove_reason text,
  -- A picture, or a reason there is none (Other needs a note).
  check ((file_path is not null) <> (no_receipt_reason is not null)),
  check (no_receipt_reason is distinct from 'other' or coalesce(btrim(note), '') <> '')
);
create index if not exists spending_receipts_request_idx on public.spending_receipts (request_id);
create unique index if not exists spending_receipts_hash_idx on public.spending_receipts (file_hash) where file_hash is not null and removed_at is null;
create index if not exists spending_receipts_similar_idx on public.spending_receipts (lower(btrim(vendor)), amount, spent_on) where removed_at is null;

create table if not exists public.spending_events (
  id bigint generated always as identity primary key,
  request_id uuid not null references public.spending_requests(id) on delete restrict,
  action text not null,
  from_status text,
  to_status text,
  reason_code text,
  note text,
  done_by uuid,
  done_by_name text,
  done_at timestamptz not null default now()
);
create index if not exists spending_events_request_idx on public.spending_events (request_id, done_at);

-- Money moved from the main account into the Paystack expenses wallet (moving the school's own money, not spending).
create table if not exists public.spending_wallet_topups (
  id uuid primary key default gen_random_uuid(),
  amount numeric(12,2) not null check (amount > 0),
  topped_on date not null,
  reference text check (reference is null or length(reference) <= 80),
  note text check (note is null or length(note) <= 300),
  recorded_by uuid references auth.users(id) on delete set null,
  recorded_by_name text,
  recorded_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references auth.users(id) on delete set null,
  void_reason text check (void_reason is null or void_reason in ('entered_twice', 'wrong_amount', 'other')),
  void_note text,
  check ((voided_at is null) = (void_reason is null)),
  check (void_reason is distinct from 'other' or coalesce(btrim(void_note), '') <> '')
);

-- Expense records: link to the request/receipt they came from, and void instead of delete.
alter table public.finance_expenses add column if not exists spending_request_id uuid references public.spending_requests(id) on delete restrict;
alter table public.finance_expenses add column if not exists spending_receipt_id uuid references public.spending_receipts(id) on delete restrict;
alter table public.finance_expenses add column if not exists voided_at timestamptz;
alter table public.finance_expenses add column if not exists voided_by uuid references auth.users(id) on delete set null;
alter table public.finance_expenses add column if not exists void_reason text;
alter table public.finance_expenses add column if not exists void_note text;
alter table public.finance_expenses drop constraint if exists finance_expenses_void_check;
alter table public.finance_expenses add constraint finance_expenses_void_check check (
  (voided_at is null) = (void_reason is null)
  and (void_reason is null or void_reason in ('entered_twice', 'wrong_details', 'not_school_expense', 'other'))
  and (void_reason is distinct from 'other' or coalesce(btrim(void_note), '') <> '')
);
create unique index if not exists finance_expenses_receipt_once_idx on public.finance_expenses (spending_receipt_id) where spending_receipt_id is not null;
create unique index if not exists finance_expenses_charge_once_idx on public.finance_expenses (spending_request_id)
  where spending_request_id is not null and spending_receipt_id is null;

insert into public.expense_categories (name, description)
values ('Bank charges', 'Transfer fees and stamp duty on payments')
on conflict (name) do nothing;

-- Staff can switch spending emails off and on like the others.
alter table public.email_preferences add column if not exists spending boolean not null default true;
alter table public.email_outbox drop constraint if exists email_outbox_category_check;
alter table public.email_outbox add constraint email_outbox_category_check
  check (category in ('notification', 'message', 'announcement', 'test', 'spending'));

create or replace function public.email_address_for(p_user uuid, p_category text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select u.email
  from auth.users u
  left join public.email_preferences p on p.user_id = u.id
  where u.id = p_user
    and u.email is not null and u.email like '%@%'
    and case p_category
          when 'notification' then coalesce(p.notifications, true)
          when 'message' then coalesce(p.messages, true)
          when 'announcement' then coalesce(p.announcements, true)
          when 'spending' then coalesce(p.spending, true)
          else true
        end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Helpers

create or replace function public.spending_lagos_today()
returns date
language sql
stable
as $$ select (now() at time zone 'Africa/Lagos')::date; $$;

create or replace function public.spending_add_working_days(p_from date, p_days int)
returns date
language plpgsql
immutable
as $$
declare
  d date := p_from;
  n int := 0;
begin
  while n < greatest(p_days, 0) loop
    d := d + 1;
    if extract(isodow from d) < 6 then
      n := n + 1;
    end if;
  end loop;
  return d;
end;
$$;

create or replace function public.spending_my_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(p.full_name), ''), p.email, 'Unknown') from public.profiles p where p.id = auth.uid();
$$;

create or replace function public.spending_name_of(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(p.full_name), ''), p.email, 'Unknown') from public.profiles p where p.id = p_user;
$$;

create or replace function public.spending_is_staff_user(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select role::text in ('super_admin', 'admin', 'teacher', 'front_desk', 'nurse') from public.profiles where id = p_user), false);
$$;

create or replace function public.spending_approve_limit(p_user uuid default auth.uid())
returns numeric
language sql
stable
security definer
set search_path = public
as $$
  select case when public.spending_is_staff_user(p_user)
              then coalesce((select approve_up_to from public.spending_permissions where user_id = p_user), 0)
              else 0 end;
$$;

create or replace function public.spending_can_pay(p_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.spending_is_staff_user(p_user)
     and coalesce((select can_pay_out from public.spending_permissions where user_id = p_user), false);
$$;

-- Admins and anyone with a spending permission see every request.
create or replace function public.spending_sees_all()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false) or public.spending_approve_limit() > 0 or public.spending_can_pay();
$$;

create or replace function public.spending_can_see(p_request uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.spending_sees_all(), false)
      or exists (select 1 from public.spending_requests r where r.id = p_request and r.requester_id = auth.uid());
$$;

create or replace function public.spending_reason_ok(p_list text, p_code text, p_note text)
returns boolean
language sql
immutable
as $$
  select p_code = any (case p_list
      when 'decline' then array['not_in_budget', 'not_needed', 'too_expensive', 'duplicate', 'missing_details', 'other']
      when 'send_back' then array['missing_details', 'wrong_amount', 'wrong_bank_details', 'need_quote', 'other']
      when 'cancel' then array['no_longer_needed', 'made_by_mistake', 'duplicate', 'other']
      when 'return' then array['receipts_unclear', 'amounts_dont_match', 'missing_receipt', 'change_not_received', 'other']
      when 'remove_receipt' then array['added_by_mistake', 'wrong_amount', 'other']
      else array[]::text[] end)
    and (p_code <> 'other' or coalesce(btrim(p_note), '') <> '');
$$;

create or replace function public.spending_log(p_request uuid, p_action text, p_from text, p_to text, p_reason text default null, p_note text default null)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.spending_events (request_id, action, from_status, to_status, reason_code, note, done_by, done_by_name)
  values (p_request, p_action, p_from, p_to, p_reason, nullif(btrim(coalesce(p_note, '')), ''), auth.uid(),
          coalesce(public.spending_my_name(), case when auth.uid() is null then 'Paystack / system' end));
$$;

-- Paystack's price list for a transfer, plus the ₦50 stamp duty on ₦10,000 or more.
create or replace function public.spending_paystack_charge(p_amount numeric)
returns numeric
language sql
immutable
as $$
  select (case when p_amount <= 5000 then 10 when p_amount <= 50000 then 25 else 50 end)
       + (case when p_amount >= 10000 then 50 else 0 end);
$$;

-- Posts the expense records for a request that is closing: one per receipt, and the bank charge. Internal.
create or replace function public.spending_post_expenses(p_request uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
  t record;
begin
  select * into r from public.spending_requests where id = p_request;
  select id, academic_year_id into t from public.academic_terms where is_active order by starts_on desc nulls last limit 1;

  insert into public.finance_expenses (academic_year_id, academic_term_id, category_id, vendor_name, description, amount,
                                       method, reference, spent_at, attachment_path, created_by, spending_request_id, spending_receipt_id)
  select t.academic_year_id, t.id, coalesce(x.category_id, r.category_id), x.vendor,
         left(r.request_no || ': ' || r.purpose || coalesce(' (' || x.note || ')', ''), 1000), x.amount,
         r.pay_method, r.request_no, (x.spent_on + time '12:00') at time zone 'Africa/Lagos', x.file_path, auth.uid(),
         r.id, x.id
  from public.spending_receipts x
  where x.request_id = r.id and x.removed_at is null
  on conflict do nothing;

  if r.charge > 0 then
    insert into public.finance_expenses (academic_year_id, academic_term_id, category_id, vendor_name, description, amount,
                                         method, reference, spent_at, created_by, spending_request_id)
    select t.academic_year_id, t.id, c.id, 'Paystack', 'Transfer charge for ' || r.request_no, r.charge,
           r.pay_method, coalesce(r.pay_reference, r.request_no), coalesce(r.paid_at, now()), auth.uid(), r.id
    from public.expense_categories c where c.name = 'Bank charges'
    on conflict do nothing;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Asking (new request, or resubmitting one that was sent back)
--
-- p: {id?, kind, category_id, purpose, amount, needed_by?,
--     payee_id? | payee: {name, bank_name, bank_code?, account_number, account_name?, checked?},
--     receipts?: [{path, hash, amount, vendor, spent_on, note?}]  -- required for supplier / reimburse}
create or replace function public.spending_save_request(p jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  s public.spending_settings;
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_kind text := p->>'kind';
  v_cat uuid := nullif(p->>'category_id', '')::uuid;
  v_purpose text := btrim(coalesce(p->>'purpose', ''));
  v_amount numeric := round(coalesce(nullif(p->>'amount', '')::numeric, 0), 2);
  v_needed date := nullif(p->>'needed_by', '')::date;
  v_payee public.spending_payees;
  v_new_payee boolean := false;
  v_old_payee uuid;
  v_other_name text;
  pe jsonb := p->'payee';
  old public.spending_requests;
  v_flags text[] := '{}';
  v_no text;
  v_year int := extract(year from public.spending_lagos_today())::int;
  v_n int;
  v_sum numeric;
  rc jsonb;
  v_budget numeric;
  v_used numeric;
begin
  if me is null or not public.spending_is_staff_user(me) then
    raise exception 'Only staff can ask for money.';
  end if;
  select * into s from public.spending_settings where id = 1;
  if v_kind is null or v_kind not in ('advance', 'supplier', 'reimburse') then
    raise exception 'Choose what kind of request this is.';
  end if;
  if v_cat is null or not exists (select 1 from public.expense_categories where id = v_cat) then
    raise exception 'Choose what the money is for (the category).';
  end if;
  if v_purpose = '' then
    raise exception 'Say what the money is for.';
  end if;
  if v_amount <= 0 then
    raise exception 'Type the amount needed.';
  end if;

  if v_id is not null then
    select * into old from public.spending_requests where id = v_id for update;
    if not found or old.requester_id <> me then
      raise exception 'You can only change your own request.';
    end if;
    if old.status <> 'sent_back' then
      raise exception 'This request can only be changed after it has been sent back to you.';
    end if;
  end if;

  -- One overdue advance blocks a new advance (retire before fresh).
  if v_kind = 'advance' and exists (
    select 1 from public.spending_requests
    where requester_id = me and kind = 'advance' and status in ('paid', 'checking') and due_by < public.spending_lagos_today()
      and (v_id is null or id <> v_id)
  ) then
    raise exception 'You have an advance that is overdue. Account for it before asking for a new one.';
  end if;

  -- Who is paid: a saved payee, or new details (which replace the old ones).
  if nullif(p->>'payee_id', '') is not null then
    select * into v_payee from public.spending_payees where id = (p->>'payee_id')::uuid and active;
    if not found then
      raise exception 'Those bank details are no longer in use. Enter them again.';
    end if;
    if v_kind in ('advance', 'reimburse') and not (v_payee.kind = 'staff' and v_payee.user_id = me) then
      raise exception 'Advances and pay-backs go to your own bank account.';
    end if;
    if v_kind = 'supplier' and v_payee.kind <> 'supplier' then
      raise exception 'Choose a supplier.';
    end if;
  elsif pe is not null then
    if coalesce(pe->>'account_number', '') !~ '^[0-9]{10}$' then
      raise exception 'The account number must be 10 digits.';
    end if;
    if v_kind = 'supplier' then
      if coalesce(btrim(pe->>'name'), '') = '' then
        raise exception 'Type the supplier''s name.';
      end if;
      select * into v_payee from public.spending_payees
      where kind = 'supplier' and active and lower(btrim(name)) = lower(btrim(pe->>'name'));
    else
      select * into v_payee from public.spending_payees where kind = 'staff' and active and user_id = me;
    end if;
    if found and (v_payee.account_number <> pe->>'account_number'
                  or coalesce(v_payee.bank_code, lower(v_payee.bank_name)) <> coalesce(nullif(pe->>'bank_code', ''), lower(btrim(pe->>'bank_name')))) then
      v_old_payee := v_payee.id;
      update public.spending_payees set active = false, deactivated_at = now() where id = v_old_payee;
      v_new_payee := true;
    elsif not found then
      v_new_payee := true;
    end if;
    if v_new_payee and v_kind = 'supplier' then
      select name into v_other_name from public.spending_payees
      where kind = 'supplier' and active and account_number = pe->>'account_number'
        and coalesce(bank_code, lower(bank_name)) = coalesce(nullif(pe->>'bank_code', ''), lower(btrim(pe->>'bank_name')));
      if v_other_name is not null then
        raise exception 'That account is already saved for the supplier "%". Choose that supplier instead.', v_other_name;
      end if;
    end if;
    if v_new_payee then
      insert into public.spending_payees (kind, user_id, name, bank_name, bank_code, account_number, account_name, account_checked_at, created_by)
      values (case when v_kind = 'supplier' then 'supplier' else 'staff' end,
              case when v_kind = 'supplier' then null else me end,
              case when v_kind = 'supplier' then btrim(pe->>'name') else coalesce(public.spending_my_name(), 'Staff') end,
              btrim(pe->>'bank_name'), nullif(btrim(coalesce(pe->>'bank_code', '')), ''), pe->>'account_number',
              nullif(btrim(coalesce(pe->>'account_name', '')), ''),
              case when coalesce((pe->>'checked')::boolean, false) then now() end, me)
      returning * into v_payee;
      if v_old_payee is not null then
        update public.spending_payees set replaced_by = v_payee.id where id = v_old_payee;
      end if;
      v_flags := v_flags || 'new_bank_details'::text;
    end if;
  else
    raise exception 'Enter the bank details for the payment.';
  end if;

  -- Possible split purchase: small requests in the same category within 7 days that together pass the check amount.
  select coalesce(sum(amount), 0) into v_sum from public.spending_requests
  where requester_id = me and category_id = v_cat and created_at >= now() - interval '7 days'
    and status not in ('declined', 'cancelled') and (v_id is null or id <> v_id);
  if v_amount <= s.split_check_amount and v_sum + v_amount > s.split_check_amount and v_sum > 0 then
    v_flags := v_flags || 'split_check'::text;
  end if;

  -- Over the category's budget for this term (when a budget exists).
  select f.budget, f.spent + f.committed into v_budget, v_used from public.spending_category_figures() f where f.category_id = v_cat;
  if v_budget is not null and v_used + v_amount > v_budget then
    v_flags := v_flags || 'over_budget'::text;
  end if;

  if v_id is null then
    insert into public.spending_counters (year, last_no) values (v_year, 1)
    on conflict (year) do update set last_no = public.spending_counters.last_no + 1
    returning last_no into v_n;
    v_no := 'SR-' || v_year || '-' || lpad(v_n::text, 5, '0');
    insert into public.spending_requests (request_no, kind, requester_id, requester_name, category_id, purpose, amount, needed_by,
                                          payee_id, payee_name, bank_name, bank_code, account_number, account_name, flags, approvals_needed)
    values (v_no, v_kind, me, public.spending_my_name(), v_cat, v_purpose, v_amount, v_needed,
            v_payee.id, v_payee.name, v_payee.bank_name, v_payee.bank_code, v_payee.account_number, v_payee.account_name,
            v_flags, case when v_amount > s.second_approval_above then 2 else 1 end)
    returning id into v_id;
    perform public.spending_log(v_id, 'submitted', null, 'submitted');
  else
    update public.spending_requests
       set kind = v_kind, category_id = v_cat, purpose = v_purpose, amount = v_amount, needed_by = v_needed,
           payee_id = v_payee.id, payee_name = v_payee.name, bank_name = v_payee.bank_name, bank_code = v_payee.bank_code,
           account_number = v_payee.account_number, account_name = v_payee.account_name, flags = v_flags,
           approvals_needed = case when v_amount > s.second_approval_above then 2 else 1 end,
           status = 'submitted', submitted_at = now(), updated_at = now()
     where id = v_id;
    -- Receipts attached when asking are replaced by the ones sent now.
    update public.spending_receipts set removed_at = now(), removed_by = me, remove_reason = 'replaced_on_resubmit'
     where request_id = v_id and stage = 'request' and removed_at is null;
    perform public.spending_log(v_id, 'resubmitted', 'sent_back', 'submitted');
  end if;

  -- Receipts or invoice (supplier / pay me back): required, and must add up to the amount.
  if v_kind in ('supplier', 'reimburse') then
    if jsonb_typeof(p->'receipts') is distinct from 'array' or jsonb_array_length(p->'receipts') = 0 then
      raise exception '%', case when v_kind = 'supplier' then 'Add a photo of the supplier''s invoice or quote.' else 'Add a photo of your receipt.' end;
    end if;
    for rc in select * from jsonb_array_elements(p->'receipts') loop
      perform public.spending_insert_receipt(v_id, 'request', rc);
    end loop;
    select coalesce(sum(amount), 0) into v_sum from public.spending_receipts where request_id = v_id and removed_at is null;
    if v_sum <> v_amount then
      raise exception 'The receipts add up to ₦% but the request is for ₦%. Make them match.', to_char(v_sum, 'FM999,999,999,990.00'), to_char(v_amount, 'FM999,999,999,990.00');
    end if;
  end if;

  return v_id;
end;
$$;

-- Adds one receipt (internal; callers check who may). rc: {path?, hash?, amount, vendor, spent_on, category_id?,
-- no_receipt_reason?, seller_phone?, note?}
create or replace function public.spending_insert_receipt(p_request uuid, p_stage text, rc jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  v_path text := nullif(rc->>'path', '');
  v_hash text := lower(nullif(rc->>'hash', ''));
  v_amount numeric := round(coalesce(nullif(rc->>'amount', '')::numeric, 0), 2);
  v_vendor text := btrim(coalesce(rc->>'vendor', ''));
  v_on date := nullif(rc->>'spent_on', '')::date;
  v_other text;
  v_id uuid;
begin
  if v_amount <= 0 then raise exception 'Type the amount on each receipt.'; end if;
  if v_vendor = '' then raise exception 'Type who was paid (the seller) for each receipt.'; end if;
  if v_on is null or v_on > public.spending_lagos_today() then raise exception 'Give the date on each receipt (not in the future).'; end if;
  if v_path is not null and v_path !~ ('^' || me::text || '/[0-9a-f-]{36}\.(jpg|png|webp|pdf)$') then
    raise exception 'That receipt picture could not be found. Add it again.';
  end if;
  if v_path is null and p_stage = 'request' then
    raise exception 'Add a photo of each receipt or invoice.';
  end if;
  if v_path is null and (coalesce(rc->>'no_receipt_reason', '') not in ('no_receipt_given', 'transport_fare', 'receipt_lost', 'other')
                         or (rc->>'no_receipt_reason' = 'other' and coalesce(btrim(rc->>'note'), '') = '')) then
    raise exception 'Add a receipt photo, or choose why there is no receipt (and explain Other).';
  end if;
  if v_hash is not null then
    select r.request_no into v_other from public.spending_receipts x join public.spending_requests r on r.id = x.request_id
    where x.file_hash = v_hash and x.removed_at is null limit 1;
    if v_other is not null then
      raise exception 'This receipt picture has already been used on %.', v_other;
    end if;
  end if;
  insert into public.spending_receipts (request_id, stage, file_path, file_hash, amount, vendor, spent_on, category_id,
                                        no_receipt_reason, seller_phone, note, added_by, added_by_name)
  values (p_request, p_stage, v_path, v_hash, v_amount, v_vendor, v_on, nullif(rc->>'category_id', '')::uuid,
          case when v_path is null then rc->>'no_receipt_reason' end,
          nullif(btrim(coalesce(rc->>'seller_phone', '')), ''), nullif(btrim(coalesce(rc->>'note', '')), ''), me, public.spending_my_name())
  returning id into v_id;

  -- Same seller, amount and date already on another receipt: flag it for the checker.
  if exists (select 1 from public.spending_receipts x where x.id <> v_id and x.removed_at is null
             and lower(btrim(x.vendor)) = lower(v_vendor) and x.amount = v_amount and x.spent_on = v_on) then
    update public.spending_requests set flags = array(select distinct unnest(flags || 'similar_receipt'::text)) where id = p_request;
  end if;
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Deciding

create or replace function public.spending_decide(p_request uuid, p_decision text, p_reason text default null, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  r public.spending_requests;
  s public.spending_settings;
  v_limit numeric := public.spending_approve_limit(me);
  v_count int;
  v_covers boolean;
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found then raise exception 'Request not found.'; end if;
  select * into s from public.spending_settings where id = 1;
  if r.status <> 'submitted' then raise exception 'This request is not waiting for a decision.'; end if;
  if r.requester_id = me then raise exception 'You can''t decide on your own request.'; end if;
  if v_limit < least(r.amount, s.second_approval_above) then
    raise exception 'Your approval limit doesn''t cover this request.';
  end if;

  if p_decision = 'approve' then
    if exists (select 1 from public.spending_approvals where request_id = r.id and approver_id = me and withdrawn_at is null) then
      raise exception 'You have already approved this request.';
    end if;
    select count(*), coalesce(bool_or(limit_at >= r.amount), false) into v_count, v_covers
    from public.spending_approvals where request_id = r.id and withdrawn_at is null;
    if v_count + 1 >= r.approvals_needed and not (v_covers or v_limit >= r.amount) then
      raise exception 'The final approval must come from someone whose limit covers ₦%.', to_char(r.amount, 'FM999,999,999,990.00');
    end if;
    insert into public.spending_approvals (request_id, approver_id, approver_name, limit_at) values (r.id, me, public.spending_my_name(), v_limit);
    if v_count + 1 >= r.approvals_needed then
      update public.spending_requests set status = 'approved', updated_at = now() where id = r.id;
      perform public.spending_log(r.id, 'approved', 'submitted', 'approved', null, p_note);
      return 'approved';
    end if;
    perform public.spending_log(r.id, 'first_approval', 'submitted', 'submitted', null, p_note);
    return 'first_approval';
  elsif p_decision in ('decline', 'send_back') then
    if not public.spending_reason_ok(p_decision, p_reason, p_note) then
      raise exception 'Choose a reason (and explain it if you choose Other).';
    end if;
    update public.spending_approvals set withdrawn_at = now() where request_id = r.id and withdrawn_at is null;
    update public.spending_requests set status = case when p_decision = 'decline' then 'declined' else 'sent_back' end, updated_at = now()
     where id = r.id;
    perform public.spending_log(r.id, case when p_decision = 'decline' then 'declined' else 'sent_back' end, 'submitted',
                                case when p_decision = 'decline' then 'declined' else 'sent_back' end, p_reason, p_note);
    return p_decision;
  end if;
  raise exception 'Unknown decision.';
end;
$$;

create or replace function public.spending_cancel(p_request uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found then raise exception 'Request not found.'; end if;
  if not (r.requester_id = auth.uid() or coalesce(public.is_admin(), false)) then
    raise exception 'Only the person who asked, or an admin, can cancel a request.';
  end if;
  if r.status not in ('submitted', 'sent_back', 'approved') then
    raise exception 'This request can''t be cancelled now (it is being paid or has been paid).';
  end if;
  if not public.spending_reason_ok('cancel', p_reason, p_note) then
    raise exception 'Choose a reason (and explain it if you choose Other).';
  end if;
  update public.spending_approvals set withdrawn_at = now() where request_id = r.id and withdrawn_at is null;
  update public.spending_requests set status = 'cancelled', updated_at = now() where id = r.id;
  perform public.spending_log(r.id, 'cancelled', r.status, 'cancelled', p_reason, p_note);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Paying out

-- Checks the person paying may pay this request. Internal.
create or replace function public.spending_check_payer(r public.spending_requests, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  s public.spending_settings;
begin
  select * into s from public.spending_settings where id = 1;
  if not public.spending_can_pay(me) then raise exception 'You don''t have permission to pay out.'; end if;
  if r.requester_id = me then raise exception 'You can''t pay out your own request.'; end if;
  if exists (select 1 from public.spending_approvals where request_id = r.id and approver_id = me and withdrawn_at is null) then
    if r.amount > s.approver_may_pay_up_to then
      raise exception 'You approved this request, so someone else must pay it out.';
    end if;
    if coalesce(btrim(p_note), '') = '' then
      raise exception 'You approved this request too. Add a note saying why no one else can pay it out.';
    end if;
  end if;
end;
$$;

-- Marks a request paid (internal): advances wait to be accounted for; the others close and post their expenses.
create or replace function public.spending_mark_paid(p_request uuid, p_method text, p_reference text, p_slip text, p_charge numeric,
                                                     p_by uuid, p_note text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
  s public.spending_settings;
  v_to text;
begin
  select * into r from public.spending_requests where id = p_request for update;
  select * into s from public.spending_settings where id = 1;
  v_to := case when r.kind = 'advance' then 'paid' else 'closed' end;
  update public.spending_requests
     set status = v_to, pay_method = p_method, pay_reference = nullif(btrim(coalesce(p_reference, '')), ''), pay_slip_path = p_slip,
         paid_at = now(), paid_by = p_by, paid_by_name = public.spending_name_of(p_by), charge = coalesce(p_charge, 0),
         due_by = case when r.kind = 'advance' then public.spending_add_working_days(public.spending_lagos_today(), s.account_within_days) end,
         closed_at = case when v_to = 'closed' then now() end, closed_by = case when v_to = 'closed' then p_by end,
         updated_at = now()
   where id = r.id;
  perform public.spending_log(r.id, 'paid', r.status, 'paid', null, p_note);
  if v_to = 'closed' then
    perform public.spending_post_expenses(r.id);
    perform public.spending_log(r.id, 'closed', 'paid', 'closed');
  end if;
  return v_to;
end;
$$;

-- Paid another way (bank app, cash, POS).
create or replace function public.spending_record_payout(p_request uuid, p_method text, p_reference text, p_slip text default null,
                                                         p_charge numeric default 0, p_note text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found then raise exception 'Request not found.'; end if;
  if r.status <> 'approved' then raise exception 'Only approved requests can be paid.'; end if;
  perform public.spending_check_payer(r, p_note);
  if p_method is null or p_method not in ('bank_app', 'cash', 'pos') then raise exception 'Choose how it was paid.'; end if;
  if p_method <> 'cash' and coalesce(btrim(p_reference), '') = '' then raise exception 'Type the transfer or POS reference.'; end if;
  if p_slip is not null and p_slip !~ ('^' || auth.uid()::text || '/[0-9a-f-]{36}\.(jpg|png|webp|pdf)$') then
    raise exception 'That slip picture could not be found. Add it again.';
  end if;
  if coalesce(p_charge, 0) < 0 or coalesce(p_charge, 0) > 10000 then raise exception 'The bank charge looks wrong.'; end if;
  return public.spending_mark_paid(r.id, p_method, p_reference, p_slip, p_charge, auth.uid(), p_note);
end;
$$;

-- Starts a Paystack payment: checks, sets "paying" and returns what the website needs to call Paystack.
create or replace function public.spending_paystack_begin(p_request uuid, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
  v_ref text;
  v_recipient text;
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found then raise exception 'Request not found.'; end if;
  if r.status <> 'approved' then raise exception 'Only approved requests can be paid.'; end if;
  perform public.spending_check_payer(r, p_note);
  if r.bank_code is null then
    raise exception 'These bank details weren''t checked with Paystack, so they can''t be paid through it. Pay another way, or send the request back.';
  end if;
  v_ref := 'greenfield-' || lower(r.request_no) || '-' || (r.paystack_attempt + 1);
  update public.spending_requests
     set status = 'paying', paystack_attempt = paystack_attempt + 1, paystack_reference = v_ref, paystack_status = 'starting',
         paystack_transfer_code = null, paystack_message = null, paying_by = auth.uid(), updated_at = now()
   where id = r.id;
  perform public.spending_log(r.id, 'paying', 'approved', 'paying', null, p_note);
  select paystack_recipient_code into v_recipient from public.spending_payees where id = r.payee_id;
  return jsonb_build_object('reference', v_ref, 'amount', r.amount, 'request_no', r.request_no, 'payee_id', r.payee_id,
                            'name', r.payee_name, 'bank_code', r.bank_code, 'account_number', r.account_number,
                            'account_name', r.account_name, 'recipient_code', v_recipient, 'purpose', r.purpose);
end;
$$;

-- What Paystack said (website server with the service key only: webhook, or after a check with Paystack).
create or replace function public.spending_paystack_result(p_reference text, p_status text, p_transfer_code text default null,
                                                           p_message text default null)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
begin
  select * into r from public.spending_requests where paystack_reference = p_reference for update;
  if not found then return 'unknown'; end if;
  if r.status <> 'paying' then
    -- Already settled. A reversal after success is flagged for people to deal with.
    if p_status = 'reversed' and r.status in ('paid', 'checking', 'closed') and not ('payment_reversed' = any (r.flags)) then
      update public.spending_requests set flags = flags || 'payment_reversed'::text, paystack_status = 'reversed', updated_at = now() where id = r.id;
      perform public.spending_log(r.id, 'payment_reversed', r.status, r.status, null, p_message);
    end if;
    return 'ignored';
  end if;
  if p_status = 'success' then
    update public.spending_requests set paystack_status = 'success', paystack_transfer_code = coalesce(p_transfer_code, paystack_transfer_code) where id = r.id;
    return public.spending_mark_paid(r.id, 'paystack', coalesce(p_transfer_code, r.paystack_transfer_code, p_reference), null,
                                     public.spending_paystack_charge(r.amount), r.paying_by, null);
  elsif p_status in ('failed', 'reversed', 'abandoned') then
    update public.spending_requests set status = 'approved', paystack_status = p_status, paystack_message = left(p_message, 300), updated_at = now() where id = r.id;
    perform public.spending_log(r.id, 'payment_failed', 'paying', 'approved', null, p_message);
    return 'failed';
  else
    -- otp, pending, received: still in progress
    update public.spending_requests set paystack_status = p_status, paystack_transfer_code = coalesce(p_transfer_code, paystack_transfer_code),
           paystack_message = left(p_message, 300), updated_at = now() where id = r.id;
    return 'waiting';
  end if;
end;
$$;

-- Remembers Paystack's recipient for a payee (service key only).
create or replace function public.spending_set_recipient(p_payee uuid, p_code text, p_account_name text)
returns void
language sql
security definer
set search_path = public
as $$
  update public.spending_payees set paystack_recipient_code = p_code,
         account_name = coalesce(nullif(btrim(p_account_name), ''), account_name), account_checked_at = now()
   where id = p_payee;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Accounting for an advance

create or replace function public.spending_add_receipt(p_request uuid, rc jsonb)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
  v_id uuid;
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found or r.requester_id <> auth.uid() then raise exception 'You can only add receipts to your own request.'; end if;
  if r.status <> 'paid' or r.kind <> 'advance' then raise exception 'Receipts are added after an advance is paid, before you send it for checking.'; end if;
  v_id := public.spending_insert_receipt(r.id, 'accounting', rc);
  perform public.spending_log(r.id, 'receipt_added', r.status, r.status, null,
          (select vendor || ' ₦' || to_char(amount, 'FM999,999,999,990.00') from public.spending_receipts where id = v_id));
  return v_id;
end;
$$;

create or replace function public.spending_remove_receipt(p_receipt uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  x public.spending_receipts;
  r public.spending_requests;
begin
  select * into x from public.spending_receipts where id = p_receipt;
  if not found or x.removed_at is not null then raise exception 'Receipt not found.'; end if;
  select * into r from public.spending_requests where id = x.request_id for update;
  if r.requester_id <> auth.uid() or r.status <> 'paid' or x.stage <> 'accounting' then
    raise exception 'Only your own receipts can be taken off, before you send them for checking.';
  end if;
  if not public.spending_reason_ok('remove_receipt', p_reason, p_note) then raise exception 'Choose a reason.'; end if;
  update public.spending_receipts set removed_at = now(), removed_by = auth.uid(), remove_reason = p_reason where id = x.id;
  perform public.spending_log(r.id, 'receipt_removed', r.status, r.status, p_reason, coalesce(p_note, x.vendor));
end;
$$;

create or replace function public.spending_send_accounting(p_request uuid, p_change numeric)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
  v_sum numeric;
  v_change numeric := round(coalesce(p_change, 0), 2);
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found or r.requester_id <> auth.uid() then raise exception 'You can only account for your own advance.'; end if;
  if r.status <> 'paid' or r.kind <> 'advance' then raise exception 'This advance isn''t waiting to be accounted for.'; end if;
  if v_change < 0 then raise exception 'The change can''t be less than zero.'; end if;
  select coalesce(sum(amount), 0) into v_sum from public.spending_receipts where request_id = r.id and removed_at is null and stage = 'accounting';
  if v_sum + v_change <> r.amount then
    raise exception 'Receipts (₦%) plus change (₦%) must equal the ₦% you were paid.',
      to_char(v_sum, 'FM999,999,999,990.00'), to_char(v_change, 'FM999,999,999,990.00'), to_char(r.amount, 'FM999,999,999,990.00');
  end if;
  update public.spending_requests set status = 'checking', change_returned = v_change, accounted_at = now(), updated_at = now() where id = r.id;
  perform public.spending_log(r.id, 'accounted', 'paid', 'checking', null,
          case when v_change > 0 then 'Change returned: ₦' || to_char(v_change, 'FM999,999,999,990.00') end);
end;
$$;

create or replace function public.spending_check_accounting(p_request uuid, p_decision text, p_reason text default null, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  r public.spending_requests;
  s public.spending_settings;
  v_unreceipted numeric;
begin
  select * into r from public.spending_requests where id = p_request for update;
  if not found then raise exception 'Request not found.'; end if;
  select * into s from public.spending_settings where id = 1;
  if r.status <> 'checking' then raise exception 'This advance isn''t waiting to be checked.'; end if;
  if r.requester_id = me then raise exception 'Someone else must check your receipts.'; end if;
  if not (public.spending_can_pay(me) or public.spending_approve_limit(me) > 0) then
    raise exception 'Only a cashier or an approver can check receipts.';
  end if;
  if p_decision = 'accept' then
    select coalesce(max(amount), 0) into v_unreceipted from public.spending_receipts
    where request_id = r.id and removed_at is null and file_path is null;
    if v_unreceipted > s.no_receipt_max and public.spending_approve_limit(me) <= 0 then
      raise exception 'An item without a receipt is over ₦%, so an approver must accept it.', to_char(s.no_receipt_max, 'FM999,999,999,990');
    end if;
    update public.spending_requests set status = 'closed', closed_at = now(), closed_by = me, updated_at = now() where id = r.id;
    perform public.spending_post_expenses(r.id);
    perform public.spending_log(r.id, 'closed', 'checking', 'closed', null, p_note);
  elsif p_decision = 'return' then
    if not public.spending_reason_ok('return', p_reason, p_note) then raise exception 'Choose a reason (and explain Other).'; end if;
    update public.spending_requests set status = 'paid', change_returned = null, accounted_at = null, updated_at = now() where id = r.id;
    perform public.spending_log(r.id, 'returned', 'checking', 'paid', p_reason, p_note);
  else
    raise exception 'Unknown decision.';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Permissions, settings, wallet top-ups, voiding expenses

create or replace function public.spending_set_permission(p_user uuid, p_approve_up_to numeric, p_can_pay boolean, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old public.spending_permissions;
  v_limit numeric := case when coalesce(p_approve_up_to, 0) > 0 then round(p_approve_up_to, 2) end;
begin
  if coalesce(public.current_role()::text, '') <> 'super_admin' then
    raise exception 'Only a super admin can give or change spending permissions.';
  end if;
  if p_user = auth.uid() and (select count(*) from public.profiles where role = 'super_admin') > 1 then
    raise exception 'Another super admin must change your own spending permissions.';
  end if;
  if not public.spending_is_staff_user(p_user) then
    raise exception 'Spending permissions are for staff accounts only.';
  end if;
  select * into old from public.spending_permissions where user_id = p_user;
  if old.approve_up_to is not distinct from v_limit and coalesce(old.can_pay_out, false) = coalesce(p_can_pay, false) then
    return;
  end if;
  insert into public.spending_permissions (user_id, approve_up_to, can_pay_out, updated_by, updated_at)
  values (p_user, v_limit, coalesce(p_can_pay, false), auth.uid(), now())
  on conflict (user_id) do update set approve_up_to = excluded.approve_up_to, can_pay_out = excluded.can_pay_out,
                                      updated_by = excluded.updated_by, updated_at = now();
  insert into public.spending_permission_log (subject, user_id, user_name, changes, note, done_by, done_by_name)
  values ('permission', p_user, public.spending_name_of(p_user),
          jsonb_build_object('approve_up_to', jsonb_build_array(old.approve_up_to, v_limit),
                             'can_pay_out', jsonb_build_array(coalesce(old.can_pay_out, false), coalesce(p_can_pay, false))),
          nullif(btrim(coalesce(p_note, '')), ''), auth.uid(), public.spending_my_name());
end;
$$;

create or replace function public.spending_save_settings(p jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  old public.spending_settings;
  new_row public.spending_settings;
begin
  if coalesce(public.current_role()::text, '') <> 'super_admin' then
    raise exception 'Only a super admin can change the spending settings.';
  end if;
  select * into old from public.spending_settings where id = 1;
  update public.spending_settings set
    second_approval_above = coalesce(nullif(p->>'second_approval_above', '')::numeric, second_approval_above),
    approver_may_pay_up_to = coalesce(nullif(p->>'approver_may_pay_up_to', '')::numeric, approver_may_pay_up_to),
    account_within_days = coalesce(nullif(p->>'account_within_days', '')::smallint, account_within_days),
    no_receipt_max = coalesce(nullif(p->>'no_receipt_max', '')::numeric, no_receipt_max),
    split_check_amount = coalesce(nullif(p->>'split_check_amount', '')::numeric, split_check_amount),
    low_balance_alert = case when p ? 'low_balance_alert' then nullif(p->>'low_balance_alert', '')::numeric else low_balance_alert end,
    updated_by = auth.uid(), updated_at = now()
  where id = 1
  returning * into new_row;
  insert into public.spending_permission_log (subject, changes, done_by, done_by_name)
  select 'settings', jsonb_object_agg(k, jsonb_build_array(to_jsonb(old) -> k, to_jsonb(new_row) -> k)), auth.uid(), public.spending_my_name()
  from unnest(array['second_approval_above', 'approver_may_pay_up_to', 'account_within_days', 'no_receipt_max', 'split_check_amount', 'low_balance_alert']) k
  where (to_jsonb(old) -> k) is distinct from (to_jsonb(new_row) -> k)
  having count(*) > 0;
end;
$$;

create or replace function public.spending_record_topup(p_amount numeric, p_on date, p_reference text, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if not (coalesce(public.is_admin(), false) or public.spending_can_pay()) then
    raise exception 'Only admins and cashiers can record wallet top-ups.';
  end if;
  if coalesce(p_amount, 0) <= 0 then raise exception 'Type the amount moved into the wallet.'; end if;
  if p_on is null or p_on > public.spending_lagos_today() then raise exception 'Give the date of the top-up (not in the future).'; end if;
  insert into public.spending_wallet_topups (amount, topped_on, reference, note, recorded_by, recorded_by_name)
  values (round(p_amount, 2), p_on, nullif(btrim(coalesce(p_reference, '')), ''), nullif(btrim(coalesce(p_note, '')), ''), auth.uid(), public.spending_my_name())
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.spending_void_topup(p_id uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not (coalesce(public.is_admin(), false) or public.spending_can_pay()) then
    raise exception 'Only admins and cashiers can correct wallet top-ups.';
  end if;
  update public.spending_wallet_topups
     set voided_at = now(), voided_by = auth.uid(), void_reason = p_reason, void_note = nullif(btrim(coalesce(p_note, '')), '')
   where id = p_id and voided_at is null;
  if not found then raise exception 'Top-up not found, or already marked as a mistake.'; end if;
end;
$$;

create or replace function public.finance_void_expense(p_id uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  e public.finance_expenses;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can correct expense records.'; end if;
  select * into e from public.finance_expenses where id = p_id for update;
  if not found or e.voided_at is not null then raise exception 'Expense not found, or already voided.'; end if;
  if e.spending_request_id is not null then
    raise exception 'This expense came from spending request records. Ask the developers to correct it so the request stays right.';
  end if;
  update public.finance_expenses set voided_at = now(), voided_by = auth.uid(), void_reason = p_reason,
         void_note = nullif(btrim(coalesce(p_note, '')), '') where id = p_id;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Figures for screens

-- Per category this term: budget (if one is set), spent (expense records), committed (requests approved or paid, not closed).
create or replace function public.spending_category_figures()
returns table (category_id uuid, name text, budget numeric, spent numeric, committed numeric)
language sql
stable
security definer
set search_path = public
as $$
  with t as (select id, academic_year_id, starts_on, ends_on from public.academic_terms where is_active order by starts_on desc nulls last limit 1)
  select c.id, c.name,
         (select sum(bl.budgeted_amount) from public.finance_budget_lines bl join public.finance_budgets b on b.id = bl.budget_id
           where bl.expense_category_id = c.id and b.academic_term_id = (select id from t)),
         coalesce((select sum(e.amount) from public.finance_expenses e
           where e.category_id = c.id and e.voided_at is null
             and e.spent_at >= coalesce((select starts_on from t), date_trunc('year', now())::date)
             and e.spent_at < coalesce((select ends_on from t) + 1, now() + interval '1 day')), 0),
         coalesce((select sum(r.amount) from public.spending_requests r
           where r.category_id = c.id and r.status in ('approved', 'paying', 'paid', 'checking')), 0)
  from public.expense_categories c
  where coalesce(public.is_staff(), false)
  order by c.name;
$$;

-- Counts for the dashboard badge and the tabs.
create or replace function public.spending_my_counts()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'to_approve', (select count(*) from public.spending_requests r, public.spending_settings s
                   where s.id = 1 and r.status = 'submitted' and r.requester_id <> auth.uid()
                     and public.spending_approve_limit() >= least(r.amount, s.second_approval_above)
                     and not exists (select 1 from public.spending_approvals a where a.request_id = r.id and a.approver_id = auth.uid() and a.withdrawn_at is null)),
    'to_pay', case when public.spending_can_pay() then (select count(*) from public.spending_requests where status in ('approved', 'paying') and requester_id <> auth.uid()) else 0 end,
    'to_check', case when public.spending_can_pay() or public.spending_approve_limit() > 0
                     then (select count(*) from public.spending_requests where status = 'checking' and requester_id <> auth.uid()) else 0 end,
    'mine_to_do', (select count(*) from public.spending_requests where requester_id = auth.uid() and status in ('sent_back', 'paid'))
  )
  where coalesce(public.is_staff(), false);
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Emails for each step (category "spending"; links to the staff dashboard)

create or replace function public.spending_email(p_user uuid, r public.spending_requests, p_subject text, p_heading text, p_body text)
returns void
language sql
security definer
set search_path = public
as $$
  select public.email_enqueue(p_user, 'spending', p_subject, p_heading, p_body, '/admin/spending/' || r.id, r.id, 1);
$$;

create or replace function public.spending_events_email()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.spending_requests;
  s public.spending_settings;
  u uuid;
  amt text;
  reason_text text;
begin
  select * into r from public.spending_requests where id = new.request_id;
  select * into s from public.spending_settings where id = 1;
  amt := '₦' || to_char(r.amount, 'FM999,999,999,990.00');
  reason_text := coalesce(initcap(replace(new.reason_code, '_', ' ')), '') || coalesce(': ' || new.note, '');

  if new.action in ('submitted', 'resubmitted', 'first_approval') then
    for u in select p.user_id from public.spending_permissions p
             where public.spending_approve_limit(p.user_id) >= least(r.amount, s.second_approval_above)
               and p.user_id <> r.requester_id
               and not exists (select 1 from public.spending_approvals a where a.request_id = r.id and a.approver_id = p.user_id and a.withdrawn_at is null)
    loop
      perform public.spending_email(u, r, r.request_no || ': ' || amt || ' waiting for your approval',
        coalesce(r.requester_name, 'A member of staff') || ' asked for ' || amt,
        r.purpose || case when new.action = 'first_approval' then E'\n\nIt has one approval and needs a second.' else '' end);
    end loop;
  elsif new.action = 'approved' then
    perform public.spending_email(r.requester_id, r, r.request_no || ' approved', 'Your request for ' || amt || ' was approved',
      'It will be paid soon. You''ll get an email when it is.');
    for u in select p.user_id from public.spending_permissions p where public.spending_can_pay(p.user_id) and p.user_id <> r.requester_id loop
      perform public.spending_email(u, r, r.request_no || ': ' || amt || ' ready to pay', 'Approved and ready to pay: ' || amt,
        coalesce(r.requester_name, '') || ': ' || r.purpose);
    end loop;
  elsif new.action in ('declined', 'sent_back') then
    perform public.spending_email(r.requester_id, r,
      r.request_no || case when new.action = 'declined' then ' declined' else ' sent back for changes' end,
      case when new.action = 'declined' then 'Your request for ' || amt || ' was declined' else 'Your request for ' || amt || ' needs changes' end,
      'Reason: ' || reason_text);
  elsif new.action = 'paid' then
    perform public.spending_email(r.requester_id, r, r.request_no || ' paid',
      case when r.kind = 'supplier' then amt || ' was paid to ' || r.payee_name else amt || ' was paid to your account' end,
      case when r.kind = 'advance' then 'Please add your receipts and any change by ' || to_char(r.due_by, 'FMDay DD Mon YYYY') || '.' else 'The request is now closed.' end);
  elsif new.action = 'payment_failed' then
    for u in select p.user_id from public.spending_permissions p where public.spending_can_pay(p.user_id) and p.user_id <> r.requester_id loop
      perform public.spending_email(u, r, r.request_no || ': Paystack payment failed', 'The Paystack payment of ' || amt || ' did not go through',
        coalesce(new.note, 'Paystack gave no reason.') || E'\n\nThe request is back in "To pay".');
    end loop;
  elsif new.action = 'payment_reversed' then
    for u in select p.user_id from public.spending_permissions p where public.spending_can_pay(p.user_id) loop
      perform public.spending_email(u, r, r.request_no || ': payment reversed by the bank', 'Paystack says the payment of ' || amt || ' was reversed',
        'Check the Paystack dashboard and the request.');
    end loop;
  elsif new.action = 'accounted' then
    for u in select p.user_id from public.spending_permissions p
             where (public.spending_can_pay(p.user_id) or public.spending_approve_limit(p.user_id) > 0) and p.user_id <> r.requester_id loop
      perform public.spending_email(u, r, r.request_no || ': receipts to check', coalesce(r.requester_name, 'Staff') || ' accounted for ' || amt,
        'Check the receipts and any change returned.');
    end loop;
  elsif new.action = 'returned' then
    perform public.spending_email(r.requester_id, r, r.request_no || ': receipts need another look', 'Your receipts for ' || amt || ' were sent back',
      'Reason: ' || reason_text);
  elsif new.action = 'closed' and r.kind = 'advance' then
    perform public.spending_email(r.requester_id, r, r.request_no || ' closed', 'Your advance of ' || amt || ' is closed', 'Thank you.');
  end if;
  return null;
exception when others then
  raise warning 'spending_events_email failed: %', sqlerrm;
  return null;
end;
$$;

drop trigger if exists spending_events_email on public.spending_events;
create trigger spending_events_email after insert on public.spending_events
  for each row execute function public.spending_events_email();

-- Daily reminders and the 7:00 summary (scheduled by 20261119b_spending_schedule.sql, weekdays).
create or replace function public.spending_daily_run()
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  today date := public.spending_lagos_today();
  s public.spending_settings;
  r public.spending_requests;
  u uuid;
  n int := 0;
  late int;
  v_body text;
begin
  select * into s from public.spending_settings where id = 1;

  -- Advances due soon or overdue
  for r in select * from public.spending_requests where status = 'paid' and kind = 'advance' and due_by is not null loop
    late := today - r.due_by;
    if late >= -2 and late <= 0 then
      perform public.spending_email(r.requester_id, r, r.request_no || ': receipts due ' || to_char(r.due_by, 'FMDay DD Mon'),
        'Please account for your advance of ₦' || to_char(r.amount, 'FM999,999,999,990.00'), 'Add your receipts and any change by ' || to_char(r.due_by, 'FMDay DD Mon') || '.');
      n := n + 1;
    elsif late > 0 then
      perform public.spending_email(r.requester_id, r, r.request_no || ': receipts overdue', 'Your advance is ' || late || ' day(s) overdue',
        'Add your receipts and any change today. You can''t get a new advance until this one is accounted for.');
      n := n + 1;
      if late >= 3 then
        for u in select p.user_id from public.spending_permissions p
                 where p.user_id <> r.requester_id
                   and (public.spending_can_pay(p.user_id)
                        or exists (select 1 from public.spending_approvals a where a.request_id = r.id and a.approver_id = p.user_id and a.withdrawn_at is null)
                        or (late >= 7 and public.spending_approve_limit(p.user_id) >= s.second_approval_above)) loop
          perform public.spending_email(u, r, r.request_no || ': advance overdue (' || late || ' days)',
            coalesce(r.requester_name, 'A member of staff') || ' hasn''t accounted for ₦' || to_char(r.amount, 'FM999,999,999,990.00'),
            'It was due on ' || to_char(r.due_by, 'FMDay DD Mon') || '.');
          n := n + 1;
        end loop;
      end if;
    end if;
  end loop;

  -- Waiting for approval for more than a working day
  for r in select * from public.spending_requests where status = 'submitted' and public.spending_add_working_days((submitted_at at time zone 'Africa/Lagos')::date, 1) < today loop
    for u in select p.user_id from public.spending_permissions p
             where public.spending_approve_limit(p.user_id) >= least(r.amount, s.second_approval_above) and p.user_id <> r.requester_id
               and not exists (select 1 from public.spending_approvals a where a.request_id = r.id and a.approver_id = p.user_id and a.withdrawn_at is null) loop
      perform public.spending_email(u, r, r.request_no || ': still waiting for approval', 'A request for ₦' || to_char(r.amount, 'FM999,999,999,990.00') || ' is still waiting',
        coalesce(r.requester_name, '') || ': ' || r.purpose);
      n := n + 1;
    end loop;
  end loop;

  -- Morning summary for cashiers and top approvers
  select 'Waiting for approval: ' || count(*) filter (where status = 'submitted') || E'\n'
      || 'Approved, waiting to be paid: ' || count(*) filter (where status in ('approved', 'paying')) || E'\n'
      || 'Receipts to check: ' || count(*) filter (where status = 'checking') || E'\n'
      || 'Money with staff (advances not yet accounted for): ₦' || to_char(coalesce(sum(amount) filter (where status in ('paid', 'checking') and kind = 'advance'), 0), 'FM999,999,999,990.00') || E'\n'
      || 'Overdue advances: ' || count(*) filter (where status = 'paid' and kind = 'advance' and due_by < today)
    into v_body
  from public.spending_requests
  having count(*) filter (where status in ('submitted', 'approved', 'paying', 'checking', 'paid')) > 0;
  if v_body is not null then
    for u in select p.user_id from public.spending_permissions p
             where public.spending_can_pay(p.user_id) or public.spending_approve_limit(p.user_id) >= s.second_approval_above loop
      perform public.email_enqueue(u, 'spending', 'Spending requests this morning', 'Spending requests: where things stand', v_body, '/admin/spending', null, 2);
      n := n + 1;
    end loop;
  end if;
  return n;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Access (RLS). Reads by policy; every write through the functions above.

alter table public.spending_settings enable row level security;
alter table public.spending_permissions enable row level security;
alter table public.spending_permission_log enable row level security;
alter table public.spending_payees enable row level security;
alter table public.spending_counters enable row level security;
alter table public.spending_requests enable row level security;
alter table public.spending_approvals enable row level security;
alter table public.spending_receipts enable row level security;
alter table public.spending_events enable row level security;
alter table public.spending_wallet_topups enable row level security;

drop policy if exists spending_settings_read on public.spending_settings;
create policy spending_settings_read on public.spending_settings for select to authenticated using (coalesce(public.is_staff(), false));
drop policy if exists spending_permissions_read on public.spending_permissions;
create policy spending_permissions_read on public.spending_permissions for select to authenticated using (coalesce(public.is_staff(), false));
drop policy if exists spending_permission_log_read on public.spending_permission_log;
create policy spending_permission_log_read on public.spending_permission_log for select to authenticated using (coalesce(public.is_admin(), false));
drop policy if exists spending_payees_read on public.spending_payees;
create policy spending_payees_read on public.spending_payees for select to authenticated
  using ((kind = 'staff' and user_id = auth.uid()) or (kind = 'supplier' and coalesce(public.is_staff(), false)) or public.spending_sees_all());
drop policy if exists spending_requests_read on public.spending_requests;
create policy spending_requests_read on public.spending_requests for select to authenticated
  using (requester_id = auth.uid() or public.spending_sees_all());
drop policy if exists spending_approvals_read on public.spending_approvals;
create policy spending_approvals_read on public.spending_approvals for select to authenticated using (public.spending_can_see(request_id));
drop policy if exists spending_receipts_read on public.spending_receipts;
create policy spending_receipts_read on public.spending_receipts for select to authenticated using (public.spending_can_see(request_id));
drop policy if exists spending_events_read on public.spending_events;
create policy spending_events_read on public.spending_events for select to authenticated using (public.spending_can_see(request_id));
drop policy if exists spending_wallet_topups_read on public.spending_wallet_topups;
create policy spending_wallet_topups_read on public.spending_wallet_topups for select to authenticated
  using (coalesce(public.is_admin(), false) or public.spending_can_pay());

revoke insert, update, delete, truncate on public.spending_settings, public.spending_permissions, public.spending_permission_log,
  public.spending_payees, public.spending_counters, public.spending_requests, public.spending_approvals, public.spending_receipts,
  public.spending_events, public.spending_wallet_topups from anon, authenticated;
revoke select on public.spending_counters from anon, authenticated;

-- FIX: money records admins only (they were open to every staff role). Staff may read category names.
drop policy if exists finance_expenses_staff_all on public.finance_expenses;
drop policy if exists finance_expenses_admin_read on public.finance_expenses;
create policy finance_expenses_admin_read on public.finance_expenses for select to authenticated using (coalesce(public.is_admin(), false));
drop policy if exists finance_expenses_admin_insert on public.finance_expenses;
create policy finance_expenses_admin_insert on public.finance_expenses for insert to authenticated
  with check (coalesce(public.is_admin(), false) and spending_request_id is null and spending_receipt_id is null and voided_at is null);
revoke update, delete, truncate on public.finance_expenses from anon, authenticated;

drop policy if exists expense_categories_staff_all on public.expense_categories;
drop policy if exists expense_categories_staff_read on public.expense_categories;
create policy expense_categories_staff_read on public.expense_categories for select to authenticated using (coalesce(public.is_staff(), false));
drop policy if exists expense_categories_admin_write on public.expense_categories;
create policy expense_categories_admin_write on public.expense_categories for all to authenticated
  using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false));

drop policy if exists finance_budgets_staff_all on public.finance_budgets;
drop policy if exists finance_budgets_admin_all on public.finance_budgets;
create policy finance_budgets_admin_all on public.finance_budgets for all to authenticated
  using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false));
drop policy if exists finance_budget_lines_staff_all on public.finance_budget_lines;
drop policy if exists finance_budget_lines_admin_all on public.finance_budget_lines;
create policy finance_budget_lines_admin_all on public.finance_budget_lines for all to authenticated
  using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false));

-- Functions: what the app may call, and the internal ones it may not.
revoke all on function public.spending_lagos_today() from public, anon;
revoke all on function public.spending_add_working_days(date, int) from public, anon;
revoke all on function public.spending_my_name() from public, anon, authenticated;
revoke all on function public.spending_name_of(uuid) from public, anon, authenticated;
revoke all on function public.spending_is_staff_user(uuid) from public, anon, authenticated;
revoke all on function public.spending_approve_limit(uuid) from public, anon;
revoke all on function public.spending_can_pay(uuid) from public, anon;
revoke all on function public.spending_sees_all() from public, anon;
revoke all on function public.spending_can_see(uuid) from public, anon;
revoke all on function public.spending_reason_ok(text, text, text) from public, anon;
revoke all on function public.spending_log(uuid, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.spending_paystack_charge(numeric) from public, anon;
revoke all on function public.spending_post_expenses(uuid) from public, anon, authenticated;
revoke all on function public.spending_insert_receipt(uuid, text, jsonb) from public, anon, authenticated;
revoke all on function public.spending_check_payer(public.spending_requests, text) from public, anon, authenticated;
revoke all on function public.spending_mark_paid(uuid, text, text, text, numeric, uuid, text) from public, anon, authenticated;
revoke all on function public.spending_paystack_result(text, text, text, text) from public, anon, authenticated;
revoke all on function public.spending_set_recipient(uuid, text, text) from public, anon, authenticated;
revoke all on function public.spending_email(uuid, public.spending_requests, text, text, text) from public, anon, authenticated;
revoke all on function public.spending_events_email() from public, anon, authenticated;
revoke all on function public.spending_daily_run() from public, anon, authenticated;
-- Used by the read policies, so signed-in people must be able to run them (they only answer about themselves).
grant execute on function public.spending_sees_all(), public.spending_can_see(uuid), public.spending_approve_limit(uuid),
  public.spending_can_pay(uuid) to authenticated;
grant execute on function public.spending_paystack_result(text, text, text, text) to service_role;
grant execute on function public.spending_set_recipient(uuid, text, text) to service_role;
grant execute on function public.spending_daily_run() to service_role;

revoke all on function public.spending_save_request(jsonb) from public, anon;
revoke all on function public.spending_decide(uuid, text, text, text) from public, anon;
revoke all on function public.spending_cancel(uuid, text, text) from public, anon;
revoke all on function public.spending_record_payout(uuid, text, text, text, numeric, text) from public, anon;
revoke all on function public.spending_paystack_begin(uuid, text) from public, anon;
revoke all on function public.spending_add_receipt(uuid, jsonb) from public, anon;
revoke all on function public.spending_remove_receipt(uuid, text, text) from public, anon;
revoke all on function public.spending_send_accounting(uuid, numeric) from public, anon;
revoke all on function public.spending_check_accounting(uuid, text, text, text) from public, anon;
revoke all on function public.spending_set_permission(uuid, numeric, boolean, text) from public, anon;
revoke all on function public.spending_save_settings(jsonb) from public, anon;
revoke all on function public.spending_record_topup(numeric, date, text, text) from public, anon;
revoke all on function public.spending_void_topup(uuid, text, text) from public, anon;
revoke all on function public.finance_void_expense(uuid, text, text) from public, anon;
revoke all on function public.spending_category_figures() from public, anon;
revoke all on function public.spending_my_counts() from public, anon;
grant execute on function public.spending_save_request(jsonb), public.spending_decide(uuid, text, text, text),
  public.spending_cancel(uuid, text, text), public.spending_record_payout(uuid, text, text, text, numeric, text),
  public.spending_paystack_begin(uuid, text), public.spending_add_receipt(uuid, jsonb),
  public.spending_remove_receipt(uuid, text, text), public.spending_send_accounting(uuid, numeric),
  public.spending_check_accounting(uuid, text, text, text), public.spending_set_permission(uuid, numeric, boolean, text),
  public.spending_save_settings(jsonb), public.spending_record_topup(numeric, date, text, text),
  public.spending_void_topup(uuid, text, text), public.finance_void_expense(uuid, text, text),
  public.spending_category_figures(), public.spending_my_counts() to authenticated;

-- Storage: receipts and payment slips, private, 2MB, pictures and PDFs, each person uploads into their own folder.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('spending-files', 'spending-files', false, 2097152, array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do update
  set public = excluded.public, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists spending_files_insert on storage.objects;
create policy spending_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'spending-files' and coalesce(public.is_staff(), false) and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists spending_files_select on storage.objects;
create policy spending_files_select on storage.objects for select to authenticated
  using (bucket_id = 'spending-files' and ((storage.foldername(name))[1] = auth.uid()::text or public.spending_sees_all()));

-- Temporary passwords admins can look up again, until the end of the term (see docs/migrations/20261119c_viewable_temporary_passwords.sql)

-- Account history: two new kinds of entry.
alter table public.account_log drop constraint if exists account_log_action_check;
alter table public.account_log add constraint account_log_action_check check (action in (
  'number_assigned', 'number_changed', 'number_removed',
  'account_created', 'password_reset', 'account_linked', 'account_unlinked',
  'slips_printed', 'settings_changed', 'duplicate_override',
  'format_change_requested', 'format_change_cancelled', 'format_change_rejected',
  'password_viewed', 'temporary_password_cleared'
));

-- One row per sign-in that currently has a school-given password. Not linked to students or guardians directly
-- (the sign-in links already say whose it is), so it never counts as something "attached" to a pupil record.
create table if not exists public.temporary_passwords (
  user_id uuid primary key references auth.users(id) on delete cascade,
  -- "v1:" + base64(iv | tag | ciphertext), AES-256-GCM, encrypted and decrypted only by the website's server.
  ciphertext text not null check (ciphertext like 'v1:%'),
  expires_at timestamptz not null,
  set_by uuid references auth.users(id) on delete set null,
  set_by_name text,
  set_at timestamptz not null default now()
);
create index if not exists temporary_passwords_expires_idx on public.temporary_passwords (expires_at);

-- No policies: nobody reads or writes the table directly. Everything goes through the functions below.
alter table public.temporary_passwords enable row level security;
revoke all on public.temporary_passwords from anon, authenticated;

-- When the current term ends (end of that day, Lagos time). Without term dates: four months from now.
create or replace function public.temporary_password_expiry()
returns timestamptz
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select ((t.ends_on + 1)::timestamp at time zone 'Africa/Lagos')
       from public.academic_terms t
      where t.ends_on is not null
        and t.ends_on >= (now() at time zone 'Africa/Lagos')::date
        and (t.starts_on is null or t.starts_on <= (now() at time zone 'Africa/Lagos')::date)
      order by t.is_active desc, t.ends_on
      limit 1),
    (select ((t.ends_on + 1)::timestamp at time zone 'Africa/Lagos')
       from public.academic_terms t
      where t.ends_on is not null and t.ends_on >= (now() at time zone 'Africa/Lagos')::date
      order by t.ends_on
      limit 1),
    now() + interval '4 months'
  )
$$;
revoke all on function public.temporary_password_expiry() from public, anon;
grant execute on function public.temporary_password_expiry() to authenticated;

-- Whose sign-in is this? For the log. Internal.
create or replace function public.account_owner(p_user uuid, out student_id uuid, out guardian_id uuid)
language sql
stable
security definer
set search_path = public
as $$
  select (select l.student_id from public.student_user_links l where l.user_id = p_user limit 1),
         (select l.guardian_id from public.guardian_user_links l where l.user_id = p_user limit 1)
$$;
revoke all on function public.account_owner(uuid) from public, anon, authenticated;

-- Admins: keep the (already scrambled) copy of a temporary password just given. Returns when it runs out.
create or replace function public.save_temporary_password(p_user uuid, p_ciphertext text)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  o record;
  v_expires timestamptz := public.temporary_password_expiry();
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can give temporary passwords.';
  end if;
  if coalesce(p_ciphertext, '') not like 'v1:%' then
    raise exception 'The password copy is not in the expected form; nothing was saved.';
  end if;
  select * into o from public.account_owner(p_user);
  if o.student_id is null and o.guardian_id is null then
    raise exception 'That sign-in is not linked to a pupil or parent.';
  end if;
  insert into public.temporary_passwords (user_id, ciphertext, expires_at, set_by, set_by_name, set_at)
  values (p_user, p_ciphertext, v_expires, auth.uid(), public.account_actor_name(), now())
  on conflict (user_id) do update
    set ciphertext = excluded.ciphertext, expires_at = excluded.expires_at, set_by = excluded.set_by,
        set_by_name = excluded.set_by_name, set_at = excluded.set_at;
  return v_expires;
end;
$$;
revoke all on function public.save_temporary_password(uuid, text) from public, anon;
grant execute on function public.save_temporary_password(uuid, text) to authenticated;

-- Admins: which sign-ins have a temporary password still in force (no password, just dates). Clears expired ones.
create or replace function public.admin_temporary_passwords()
returns table (user_id uuid, expires_at timestamptz, set_by_name text, set_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not coalesce(public.is_admin(), false) then
    return;
  end if;
  delete from public.temporary_passwords t where t.expires_at <= now();
  return query select t.user_id, t.expires_at, t.set_by_name, t.set_at from public.temporary_passwords t;
end;
$$;
revoke all on function public.admin_temporary_passwords() from public, anon;
grant execute on function public.admin_temporary_passwords() to authenticated;

-- Admins: look temporary passwords up again (scrambled; the website unscrambles them). Every look-up is logged.
create or replace function public.view_temporary_passwords(p_users uuid[], p_purpose text default 'Looked up')
returns table (user_id uuid, ciphertext text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  o record;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can look up temporary passwords.';
  end if;
  if coalesce(array_length(p_users, 1), 0) > 200 then
    raise exception 'Look up at most 200 at a time.';
  end if;
  delete from public.temporary_passwords t where t.expires_at <= now();
  for r in select t.* from public.temporary_passwords t where t.user_id = any (p_users) loop
    select * into o from public.account_owner(r.user_id);
    insert into public.account_log (action, student_id, guardian_id, user_id, subject_name, admission_number, detail, done_by, done_by_name)
    select 'password_viewed', o.student_id, o.guardian_id, r.user_id,
      coalesce((select trim(concat_ws(' ', s.first_name, s.last_name)) from public.students s where s.id = o.student_id),
               (select g.full_name from public.guardians g where g.id = o.guardian_id)),
      (select s.admission_number from public.students s where s.id = o.student_id),
      left(coalesce(nullif(trim(p_purpose), ''), 'Looked up'), 200),
      auth.uid(), public.account_actor_name();
    user_id := r.user_id;
    ciphertext := r.ciphertext;
    expires_at := r.expires_at;
    return next;
  end loop;
end;
$$;
revoke all on function public.view_temporary_passwords(uuid[], text) from public, anon;
grant execute on function public.view_temporary_passwords(uuid[], text) to authenticated;

-- Parents and pupils: called after they choose their own password. Deletes the school's copy and records it.
create or replace function public.clear_my_temporary_password()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o record;
begin
  if auth.uid() is null then
    return;
  end if;
  delete from public.temporary_passwords where user_id = auth.uid();
  if found then
    select * into o from public.account_owner(auth.uid());
    insert into public.account_log (action, student_id, guardian_id, user_id, subject_name, detail, done_by, done_by_name)
    values ('temporary_password_cleared', o.student_id, o.guardian_id, auth.uid(),
      coalesce((select trim(concat_ws(' ', s.first_name, s.last_name)) from public.students s where s.id = o.student_id),
               (select g.full_name from public.guardians g where g.id = o.guardian_id)),
      'Chose their own password; the school''s copy was deleted', auth.uid(), public.account_actor_name());
  end if;
end;
$$;
revoke all on function public.clear_my_temporary_password() from public, anon;
grant execute on function public.clear_my_temporary_password() to authenticated;


-- Payment corrections (see docs/migrations/20261120_payment_corrections.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Reversal details and the link from a corrected payment to the one it replaces
-- ---------------------------------------------------------------------------------------------------------------

alter table public.finance_payment_transactions
  add column if not exists void_reason text,
  add column if not exists void_note text,
  add column if not exists voided_at timestamptz,
  add column if not exists voided_by uuid references auth.users(id) on delete set null,
  add column if not exists voided_by_name text,
  add column if not exists corrects_payment_id uuid references public.finance_payment_transactions(id);

do $$
begin
  alter table public.finance_payment_transactions
    add constraint finance_payment_transactions_void_reason_check check (
      coalesce(void_reason, '') in ('', 'wrong_amount', 'wrong_pupil', 'wrong_details', 'duplicate', 'bank_reversed', 'not_received', 'other')
      and (coalesce(void_reason, '') <> 'other' or length(trim(coalesce(void_note, ''))) >= 3)
    );
exception when duplicate_object then null;
end $$;

create index if not exists finance_payment_transactions_corrects_idx
  on public.finance_payment_transactions (corrects_payment_id) where corrects_payment_id is not null;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. The payment history (written only by the triggers below)
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.finance_payment_log (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references public.finance_payment_transactions(id),
  action text not null check (action in ('recorded', 'details_changed', 'invoice_linked', 'invoice_unlinked', 'allocation_changed', 'reversed')),
  invoice_id uuid references public.finance_invoices(id) on delete set null,
  invoice_number text,
  amount numeric(12,2),
  changes jsonb not null default '{}'::jsonb,
  reason text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);

create index if not exists finance_payment_log_payment_idx on public.finance_payment_log (payment_id, created_at);
create index if not exists finance_payment_log_created_idx on public.finance_payment_log (created_at desc);

alter table public.finance_payment_log enable row level security;
drop policy if exists finance_payment_log_admin_select on public.finance_payment_log;
create policy finance_payment_log_admin_select on public.finance_payment_log
  for select to authenticated using (coalesce(public.is_admin(), false));
revoke insert, update, delete, truncate on public.finance_payment_log from anon, authenticated;

create or replace function public.finance_payment_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select coalesce(nullif(trim(p.full_name), ''), p.email) from public.profiles p where p.id = auth.uid()),
    case when auth.uid() is null then 'The website (automatic)' end
  );
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Only admins can see or change payments and their invoice links (was: every staff role)
-- ---------------------------------------------------------------------------------------------------------------

drop policy if exists finance_payment_transactions_staff_all on public.finance_payment_transactions;
drop policy if exists finance_payment_transactions_admin_select on public.finance_payment_transactions;
drop policy if exists finance_payment_transactions_admin_insert on public.finance_payment_transactions;
drop policy if exists finance_payment_transactions_admin_update on public.finance_payment_transactions;
create policy finance_payment_transactions_admin_select on public.finance_payment_transactions
  for select to authenticated using (coalesce(public.is_admin(), false));
create policy finance_payment_transactions_admin_insert on public.finance_payment_transactions
  for insert to authenticated with check (coalesce(public.is_admin(), false));
create policy finance_payment_transactions_admin_update on public.finance_payment_transactions
  for update to authenticated using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false));
revoke delete, truncate on public.finance_payment_transactions from anon, authenticated;

drop policy if exists finance_payment_allocations_staff_all on public.finance_payment_allocations;
drop policy if exists finance_payment_allocations_admin_all on public.finance_payment_allocations;
create policy finance_payment_allocations_admin_all on public.finance_payment_allocations
  for all to authenticated using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false));

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Lock recorded payments
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.finance_payment_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_reversing boolean := coalesce(current_setting('app.payment_reverse', true), '') = 'on';
begin
  if tg_op = 'DELETE' then
    raise exception 'Payments are never deleted. Reverse it with a reason instead.';
  end if;

  if tg_op = 'INSERT' then
    if new.status::text = 'void' then
      raise exception 'Record the payment first; reverse it afterwards with a reason.';
    end if;
    new.void_reason := null; new.void_note := null; new.voided_at := null; new.voided_by := null; new.voided_by_name := null;
    if new.corrects_payment_id is not null and not exists (
      select 1 from public.finance_payment_transactions t where t.id = new.corrects_payment_id and t.status::text = 'void'
    ) then
      raise exception 'Reverse the wrong payment before entering the correct one.';
    end if;
    return new;
  end if;

  -- UPDATE. A parent, pupil or term being removed elsewhere clears the link (foreign key "set null"); allow that.
  if pg_trigger_depth() > 1
     and new.amount = old.amount and new.status = old.status and new.paid_at = old.paid_at
     and (new.guardian_id is not distinct from old.guardian_id or new.guardian_id is null)
     and (new.student_id is not distinct from old.student_id or new.student_id is null)
     and (new.academic_year_id is not distinct from old.academic_year_id or new.academic_year_id is null)
     and (new.academic_term_id is not distinct from old.academic_term_id or new.academic_term_id is null)
     and (new.received_by is not distinct from old.received_by or new.received_by is null)
     and (new.voided_by is not distinct from old.voided_by or new.voided_by is null) then
    return new;
  end if;

  if new.direction is distinct from old.direction
     or new.guardian_id is distinct from old.guardian_id
     or new.student_id is distinct from old.student_id
     or new.academic_year_id is distinct from old.academic_year_id
     or new.academic_term_id is distinct from old.academic_term_id
     or new.amount is distinct from old.amount
     or new.currency is distinct from old.currency
     or new.provider is distinct from old.provider
     or new.provider_txn_id is distinct from old.provider_txn_id
     or new.method is distinct from old.method
     or new.paid_at is distinct from old.paid_at
     or new.received_by is distinct from old.received_by
     or new.created_at is distinct from old.created_at
     or new.corrects_payment_id is distinct from old.corrects_payment_id then
    raise exception 'A recorded payment can''t be changed. Reverse it with a reason, then enter the correct payment.';
  end if;

  if old.status::text = 'void' and new.status::text <> 'void' then
    raise exception 'A reversed payment stays reversed. Enter the payment again instead.';
  end if;

  if (new.status is distinct from old.status
      or new.void_reason is distinct from old.void_reason
      or new.void_note is distinct from old.void_note
      or new.voided_at is distinct from old.voided_at
      or new.voided_by is distinct from old.voided_by
      or new.voided_by_name is distinct from old.voided_by_name)
     and not v_reversing then
    raise exception 'Use "Reverse this payment" and choose a reason.';
  end if;

  return new;
end;
$$;

drop trigger if exists finance_payment_guard on public.finance_payment_transactions;
create trigger finance_payment_guard
  before insert or update or delete on public.finance_payment_transactions
  for each row execute function public.finance_payment_guard();

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Log every payment step
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.finance_payment_log_txn()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_changes jsonb := '{}'::jsonb;
begin
  if tg_op = 'INSERT' then
    insert into public.finance_payment_log (payment_id, action, amount, changes, done_by, done_by_name)
    values (
      new.id, 'recorded', new.amount,
      jsonb_strip_nulls(jsonb_build_object(
        'direction', new.direction, 'method', new.method, 'paid_at', new.paid_at, 'reference', new.reference,
        'student_id', new.student_id, 'guardian_id', new.guardian_id, 'provider', new.provider,
        'corrects_payment_id', new.corrects_payment_id
      )),
      auth.uid(), public.finance_payment_actor_name()
    );
    return new;
  end if;

  if new.status::text = 'void' and old.status::text <> 'void' then
    insert into public.finance_payment_log (payment_id, action, amount, reason, changes, done_by, done_by_name)
    values (new.id, 'reversed', new.amount, new.void_reason, jsonb_strip_nulls(jsonb_build_object('note', new.void_note)), auth.uid(), public.finance_payment_actor_name());
    return new;
  end if;

  if new.reference is distinct from old.reference then
    v_changes := v_changes || jsonb_build_object('reference', jsonb_build_object('from', old.reference, 'to', new.reference));
  end if;
  if new.notes is distinct from old.notes then
    v_changes := v_changes || jsonb_build_object('notes', jsonb_build_object('from', old.notes, 'to', new.notes));
  end if;
  if v_changes <> '{}'::jsonb then
    insert into public.finance_payment_log (payment_id, action, changes, done_by, done_by_name)
    values (new.id, 'details_changed', v_changes, auth.uid(), public.finance_payment_actor_name());
  end if;
  return new;
end;
$$;

drop trigger if exists finance_payment_log_txn on public.finance_payment_transactions;
create trigger finance_payment_log_txn
  after insert or update on public.finance_payment_transactions
  for each row execute function public.finance_payment_log_txn();

-- Invoice links. Removing or changing a link needs move_payment_invoice (which gives a reason), except when the
-- invoice itself is being removed elsewhere (foreign key cascade).
create or replace function public.finance_allocation_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_status text;
begin
  if tg_op = 'UPDATE' and new.amount = old.amount and new.invoice_id = old.invoice_id
     and new.payment_transaction_id = old.payment_transaction_id then
    return new; -- the same link saved again (e.g. an online payment notice sent twice)
  end if;
  if tg_op = 'INSERT' then
    select t.status::text into v_status from public.finance_payment_transactions t where t.id = new.payment_transaction_id;
    if v_status = 'void' then
      raise exception 'That payment has been reversed, so it can''t be linked to an invoice.';
    end if;
    if new.amount <= 0 then
      raise exception 'The amount paid towards an invoice must be more than zero.';
    end if;
    return new;
  end if;
  if pg_trigger_depth() > 1 or coalesce(current_setting('app.payment_move', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  raise exception 'Use "Move to another invoice" and give a reason.';
end;
$$;

drop trigger if exists finance_allocation_guard on public.finance_payment_allocations;
create trigger finance_allocation_guard
  before insert or update or delete on public.finance_payment_allocations
  for each row execute function public.finance_allocation_guard();

create or replace function public.finance_payment_log_alloc()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reason text := nullif(current_setting('app.payment_reason', true), '');
  r record;
begin
  if tg_op = 'UPDATE' and new.amount = old.amount and new.invoice_id = old.invoice_id then
    return new;
  end if;
  r := case when tg_op = 'DELETE' then old else new end;
  -- The payment may be gone only if a whole test database is being cleared; skip quietly then.
  if not exists (select 1 from public.finance_payment_transactions t where t.id = r.payment_transaction_id) then
    return r;
  end if;
  insert into public.finance_payment_log (payment_id, action, invoice_id, invoice_number, amount, reason, changes, done_by, done_by_name)
  values (
    r.payment_transaction_id,
    case tg_op when 'INSERT' then 'invoice_linked' when 'DELETE' then 'invoice_unlinked' else 'allocation_changed' end,
    case when tg_op = 'DELETE' and not exists (select 1 from public.finance_invoices i where i.id = r.invoice_id) then null else r.invoice_id end,
    (select i.invoice_no from public.finance_invoices i where i.id = r.invoice_id),
    r.amount,
    v_reason,
    case when tg_op = 'UPDATE' then jsonb_build_object('amount', jsonb_build_object('from', old.amount, 'to', new.amount)) else '{}'::jsonb end,
    auth.uid(), public.finance_payment_actor_name()
  );
  return r;
end;
$$;

drop trigger if exists finance_payment_log_alloc on public.finance_payment_allocations;
create trigger finance_payment_log_alloc
  after insert or update or delete on public.finance_payment_allocations
  for each row execute function public.finance_payment_log_alloc();

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Reverse a payment, and move a payment to another invoice
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.reverse_payment(p_payment uuid, p_reason text, p_note text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  t record;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
  v_line uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can reverse payments';
  end if;
  if coalesce(p_reason, '') not in ('wrong_amount', 'wrong_pupil', 'wrong_details', 'duplicate', 'bank_reversed', 'not_received', 'other') then
    raise exception 'Choose a reason from the list';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 3 then
    raise exception 'Type the reason when you choose Other';
  end if;

  select * into t from public.finance_payment_transactions where id = p_payment for update;
  if not found then
    raise exception 'That payment no longer exists';
  end if;
  if t.status::text = 'void' then
    raise exception 'That payment has already been reversed';
  end if;

  perform set_config('app.payment_reverse', 'on', true);
  update public.finance_payment_transactions
     set status = 'void',
         void_reason = p_reason,
         void_note = v_note,
         voided_at = now(),
         voided_by = auth.uid(),
         voided_by_name = public.finance_payment_actor_name()
   where id = p_payment;
  perform set_config('app.payment_reverse', 'off', true);

  -- A payment matched from the bank goes back to the bank inbox so the line can be matched again.
  update public.finance_bank_lines
     set status = 'pending', payment_transaction_id = null, recorded_by = null, recorded_at = null
   where payment_transaction_id = p_payment
  returning id into v_line;

  return jsonb_build_object('payment_id', p_payment, 'bank_line_reopened', v_line is not null);
end;
$$;

revoke all on function public.reverse_payment(uuid, text, text) from public, anon;
grant execute on function public.reverse_payment(uuid, text, text) to authenticated;

-- Moves the whole payment to one invoice (or to "paid in advance" when p_invoice is null). Pays the invoice up to
-- what it still owes; anything over stays as paid in advance.
create or replace function public.move_payment_invoice(p_payment uuid, p_invoice uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  t record;
  inv record;
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_balance numeric := 0;
  v_alloc numeric := 0;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can move payments';
  end if;
  if length(coalesce(v_reason, '')) < 3 then
    raise exception 'Say why the payment is being moved';
  end if;

  select * into t from public.finance_payment_transactions where id = p_payment for update;
  if not found then
    raise exception 'That payment no longer exists';
  end if;
  if t.status::text = 'void' then
    raise exception 'That payment has been reversed, so it can''t be moved';
  end if;
  if t.direction::text <> 'inflow' then
    raise exception 'Only money received can be put towards an invoice';
  end if;

  if p_invoice is not null then
    select i.id, i.student_id, i.status::text as status into inv from public.finance_invoices i where i.id = p_invoice;
    if not found then
      raise exception 'That invoice no longer exists';
    end if;
    if inv.status = 'void' then
      raise exception 'That invoice is cancelled';
    end if;
    if t.student_id is not null and inv.student_id is distinct from t.student_id then
      raise exception 'That invoice is for a different pupil. If the payment was for another pupil, reverse it and enter it again.';
    end if;
  end if;

  perform set_config('app.payment_move', 'on', true);
  perform set_config('app.payment_reason', v_reason, true);
  delete from public.finance_payment_allocations where payment_transaction_id = p_payment;
  if p_invoice is not null then
    select coalesce(b.balance, 0) into v_balance from public.finance_invoice_balances b where b.invoice_id = p_invoice;
    v_alloc := least(t.amount, greatest(v_balance, 0));
    if v_alloc > 0 then
      insert into public.finance_payment_allocations (payment_transaction_id, invoice_id, amount)
      values (p_payment, p_invoice, v_alloc);
    end if;
  end if;
  perform set_config('app.payment_move', 'off', true);
  perform set_config('app.payment_reason', '', true);

  return jsonb_build_object('allocated', v_alloc, 'on_account', t.amount - v_alloc);
end;
$$;

revoke all on function public.move_payment_invoice(uuid, uuid, text) from public, anon;
grant execute on function public.move_payment_invoice(uuid, uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Bank matching: a line whose payment was reversed can be recorded again
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.record_bank_line_unchecked(p_line uuid, p_invoice uuid, p_student uuid, p_by uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  l record;
  inv record;
  v_student uuid := p_student;
  v_guardian uuid;
  v_year uuid;
  v_term uuid;
  v_balance numeric := 0;
  v_alloc numeric := 0;
  v_txn uuid;
  v_key text;
  v_n int := 1;
begin
  select * into l from public.finance_bank_lines where id = p_line for update;
  if not found then
    raise exception 'That bank line no longer exists';
  end if;
  if l.status <> 'pending' then
    raise exception 'That bank line was already recorded or ignored';
  end if;

  if p_invoice is not null then
    select i.student_id, i.bill_to_guardian_id, i.academic_year_id, i.academic_term_id, i.status
      into inv
      from public.finance_invoices i
      where i.id = p_invoice;
    if not found then
      raise exception 'That invoice no longer exists';
    end if;
    if inv.status = 'void' then
      raise exception 'That invoice is void';
    end if;
    v_student := coalesce(v_student, inv.student_id);
    v_guardian := inv.bill_to_guardian_id;
    v_year := inv.academic_year_id;
    v_term := inv.academic_term_id;
    select coalesce(b.balance, 0) into v_balance from public.finance_invoice_balances b where b.invoice_id = p_invoice;
  end if;

  if v_student is null and p_invoice is null then
    raise exception 'Choose the student or invoice this payment is for';
  end if;

  if v_guardian is null and v_student is not null then
    select sg.guardian_id into v_guardian
      from public.student_guardians sg
      where sg.student_id = v_student
      order by sg.is_primary desc
      limit 1;
  end if;

  -- The bank line's fingerprint is the payment's key. If an earlier payment from this line was reversed, the
  -- reversed one keeps its key and the new one gets the next free key (fingerprint#2, #3 ...).
  v_key := l.fingerprint;
  while exists (select 1 from public.finance_payment_transactions t where t.provider = 'bank' and t.provider_txn_id = v_key) loop
    v_n := v_n + 1;
    v_key := l.fingerprint || '#' || v_n;
  end loop;

  insert into public.finance_payment_transactions (
    direction, guardian_id, student_id, academic_year_id, academic_term_id, amount, currency,
    provider, provider_txn_id, method, reference, notes, paid_at, status, received_by
  )
  values (
    'inflow', v_guardian, v_student, v_year, v_term, l.amount, 'NGN',
    'bank', v_key, 'transfer',
    coalesce(nullif(l.bank_reference, ''), left(l.narration, 120)),
    'From the bank ' || l.source || ': ' || l.narration,
    case when l.txn_date is null then now() else (l.txn_date::text || ' 12:00:00+01')::timestamptz end,
    'posted', p_by
  )
  returning id into v_txn;

  if p_invoice is not null and v_balance > 0 then
    v_alloc := least(l.amount, v_balance);
    insert into public.finance_payment_allocations (payment_transaction_id, invoice_id, amount)
    values (v_txn, p_invoice, v_alloc);
  end if;

  update public.finance_bank_lines
     set status = 'recorded',
         match_student_id = v_student,
         match_invoice_id = p_invoice,
         payment_transaction_id = v_txn,
         recorded_by = p_by,
         recorded_at = now()
   where id = p_line;

  return jsonb_build_object('payment_id', v_txn, 'allocated', v_alloc, 'on_account', l.amount - v_alloc);
end;
$$;

revoke all on function public.record_bank_line_unchecked(uuid, uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.record_bank_line_unchecked(uuid, uuid, uuid, uuid) to service_role;

-- Payment plans, default fees, early payment discounts; balance lists no longer readable by everyone (see docs/migrations/20261122_payment_plans.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- 1. Balance lists: staff see all, a parent sees only their own family, signed-out sees nothing
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.can_see_family_money(p_guardian uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_staff(), false)
      or exists (select 1 from public.guardian_user_links gul where gul.user_id = auth.uid() and gul.guardian_id = p_guardian);
$$;
revoke all on function public.can_see_family_money(uuid) from public, anon;
grant execute on function public.can_see_family_money(uuid) to authenticated;

create or replace view public.finance_invoice_totals as
 select
   i.id as invoice_id,
   i.invoice_no,
   i.bill_to_guardian_id,
   i.student_id,
   i.academic_year_id,
   i.academic_term_id,
   i.issue_date,
   i.due_date,
   i.status,
   i.currency,
   coalesce(
     (
       select sum(ii.quantity * ii.unit_amount)
       from public.finance_invoice_items ii
       where ii.invoice_id = i.id
     ),
     0
   ) as items_total,
   coalesce(
     (
       select sum(a.amount)
       from public.finance_invoice_adjustments a
       where a.invoice_id = i.id
         and a.type in ('discount','waiver','writeoff')
     ),
     0
   ) as adjustments_minus_total,
   coalesce(
     (
       select sum(a.amount)
       from public.finance_invoice_adjustments a
       where a.invoice_id = i.id
         and a.type = 'penalty'
     ),
     0
   ) as adjustments_plus_total
 from public.finance_invoices i
 where public.can_see_family_money(i.bill_to_guardian_id);

create or replace view public.finance_guardian_balances as
 select
   g.id as guardian_id,
   g.full_name,
   g.email,
   g.phone,
   coalesce(sum(b.invoice_total), 0) as invoiced_total,
   coalesce(sum(b.allocated_total), 0) as paid_total,
   coalesce(sum(b.balance), 0) as outstanding_total
 from public.guardians g
 left join public.finance_invoice_balances b on b.bill_to_guardian_id = g.id
 where (b.status is null or b.status <> 'void')
   and public.can_see_family_money(g.id)
 group by g.id, g.full_name, g.email, g.phone;

revoke all on public.finance_invoice_totals, public.finance_invoice_balances, public.finance_guardian_balances from anon;
revoke insert, update, delete, truncate on public.finance_invoice_totals, public.finance_invoice_balances, public.finance_guardian_balances from authenticated;
grant select on public.finance_invoice_totals, public.finance_invoice_balances, public.finance_guardian_balances to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Invoices: staff read, admins write
-- ---------------------------------------------------------------------------------------------------------------

do $$
declare t text;
begin
  foreach t in array array['finance_invoices', 'finance_invoice_items', 'finance_invoice_adjustments'] loop
    execute format('drop policy if exists %I on public.%I', t || '_staff_all', t);
    execute format('drop policy if exists %I on public.%I', t || '_staff_select', t);
    execute format('drop policy if exists %I on public.%I', t || '_admin_write', t);
    execute format('create policy %I on public.%I for select to authenticated using (coalesce(public.is_staff(), false))', t || '_staff_select', t);
    execute format('create policy %I on public.%I for all to authenticated using (coalesce(public.is_admin(), false)) with check (coalesce(public.is_admin(), false))', t || '_admin_write', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Tuition fee types
-- ---------------------------------------------------------------------------------------------------------------

alter table public.revenue_categories add column if not exists is_tuition boolean not null default false;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Tables
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.fee_payment_plans (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.finance_invoices(id) on delete restrict,
  instalments smallint not null check (instalments between 2 and 5),
  -- The invoice total when the plan was agreed; the payments are percentages of this (snapshot, on purpose).
  plan_total numeric(12,2) not null check (plan_total > 0),
  status text not null default 'active' check (status in ('active', 'cancelled')),
  agreed_via text not null check (agreed_via in ('portal', 'paper')),
  -- Portal: the name the parent typed. Paper: the name of the parent who signed.
  agreed_name text not null check (length(btrim(agreed_name)) >= 3),
  agreed_at timestamptz not null default now(),
  agreed_by uuid references auth.users(id) on delete set null,
  policy_version text not null,
  recorded_by uuid references auth.users(id) on delete set null,
  recorded_by_name text,
  cancelled_at timestamptz,
  cancelled_by uuid references auth.users(id) on delete set null,
  cancelled_by_name text,
  cancel_reason text check (cancel_reason in ('paid_in_full', 'wrong_plan', 'parent_request', 'invoice_changed', 'other')),
  cancel_note text,
  created_at timestamptz not null default now(),
  check ((status = 'cancelled') = (cancelled_at is not null and cancel_reason is not null))
);
create unique index if not exists fee_payment_plans_one_active on public.fee_payment_plans (invoice_id) where status = 'active';
create index if not exists fee_payment_plans_invoice_idx on public.fee_payment_plans (invoice_id);

create table if not exists public.fee_payment_plan_instalments (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.fee_payment_plans(id) on delete restrict,
  seq smallint not null check (seq between 1 and 5),
  percent numeric(5,2) not null check (percent > 0 and percent <= 100),
  amount numeric(12,2) not null check (amount > 0),
  due_date date not null,
  due_label text not null,
  unique (plan_id, seq)
);
create index if not exists fee_payment_plan_instalments_due_idx on public.fee_payment_plan_instalments (due_date);

create table if not exists public.fee_plan_default_charges (
  id uuid primary key default gen_random_uuid(),
  instalment_id uuid not null unique references public.fee_payment_plan_instalments(id) on delete restrict,
  invoice_id uuid not null references public.finance_invoices(id) on delete restrict,
  status text not null check (status in ('charged', 'waived', 'removed')),
  amount numeric(12,2) not null default 0 check (amount >= 0),
  adjustment_id uuid references public.finance_invoice_adjustments(id) on delete restrict,
  reason text check (reason in ('paid_not_recorded', 'agreed_extension', 'hardship', 'charged_by_mistake', 'other')),
  note text,
  decided_at timestamptz not null default now(),
  decided_by uuid references auth.users(id) on delete set null,
  decided_by_name text,
  removed_at timestamptz,
  removed_by_name text
);
create index if not exists fee_plan_default_charges_invoice_idx on public.fee_plan_default_charges (invoice_id);

create table if not exists public.fee_early_discounts (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.finance_invoices(id) on delete restrict,
  option text not null check (option in ('two_sessions', 'one_session', 'one_term', 'two_weeks')),
  percent numeric(5,2) not null,
  tuition_total numeric(12,2) not null,
  amount numeric(12,2) not null check (amount > 0),
  status text not null default 'applied' check (status in ('applied', 'removed')),
  adjustment_id uuid references public.finance_invoice_adjustments(id) on delete restrict,
  note text,
  applied_at timestamptz not null default now(),
  applied_by uuid references auth.users(id) on delete set null,
  applied_by_name text,
  removed_at timestamptz,
  removed_by_name text,
  remove_reason text
);
create unique index if not exists fee_early_discounts_one_applied on public.fee_early_discounts (invoice_id) where status = 'applied';

create table if not exists public.fee_plan_events (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.finance_invoices(id) on delete restrict,
  plan_id uuid references public.fee_payment_plans(id) on delete restrict,
  action text not null,
  detail jsonb not null default '{}'::jsonb,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);
create index if not exists fee_plan_events_invoice_idx on public.fee_plan_events (invoice_id, created_at desc);

alter table public.fee_payment_plans enable row level security;
alter table public.fee_payment_plan_instalments enable row level security;
alter table public.fee_plan_default_charges enable row level security;
alter table public.fee_early_discounts enable row level security;
alter table public.fee_plan_events enable row level security;

-- Reads: admins see everything; a parent sees their own family's plans, instalments, fees and discounts.
-- Teachers, front desk and the nurse see none of it. Nobody writes directly: only the functions below.
create or replace function public.fee_parent_owns_invoice(p_invoice uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.finance_invoices i
    join public.guardian_user_links gul on gul.guardian_id = i.bill_to_guardian_id
    where i.id = p_invoice and gul.user_id = auth.uid()
  );
$$;
revoke all on function public.fee_parent_owns_invoice(uuid) from public, anon;
grant execute on function public.fee_parent_owns_invoice(uuid) to authenticated;

drop policy if exists fee_payment_plans_read on public.fee_payment_plans;
create policy fee_payment_plans_read on public.fee_payment_plans for select to authenticated
  using (coalesce(public.is_admin(), false) or public.fee_parent_owns_invoice(invoice_id));

drop policy if exists fee_payment_plan_instalments_read on public.fee_payment_plan_instalments;
create policy fee_payment_plan_instalments_read on public.fee_payment_plan_instalments for select to authenticated
  using (
    coalesce(public.is_admin(), false)
    or exists (select 1 from public.fee_payment_plans p where p.id = plan_id and public.fee_parent_owns_invoice(p.invoice_id))
  );

drop policy if exists fee_plan_default_charges_read on public.fee_plan_default_charges;
create policy fee_plan_default_charges_read on public.fee_plan_default_charges for select to authenticated
  using (coalesce(public.is_admin(), false) or (status = 'charged' and public.fee_parent_owns_invoice(invoice_id)));

drop policy if exists fee_early_discounts_read on public.fee_early_discounts;
create policy fee_early_discounts_read on public.fee_early_discounts for select to authenticated
  using (coalesce(public.is_admin(), false) or (status = 'applied' and public.fee_parent_owns_invoice(invoice_id)));

drop policy if exists fee_plan_events_admin_read on public.fee_plan_events;
create policy fee_plan_events_admin_read on public.fee_plan_events for select to authenticated
  using (coalesce(public.is_admin(), false));

revoke insert, update, delete, truncate on public.fee_payment_plans, public.fee_payment_plan_instalments,
  public.fee_plan_default_charges, public.fee_early_discounts, public.fee_plan_events from anon, authenticated;
revoke select on public.fee_payment_plans, public.fee_payment_plan_instalments,
  public.fee_plan_default_charges, public.fee_early_discounts, public.fee_plan_events from anon;

-- An adjustment made by a default fee or a discount can only be removed through its function (with a reason).
create or replace function public.fee_adjustment_guard()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if coalesce(current_setting('app.fee_plan_change', true), '') = 'on' then
    return coalesce(new, old);
  end if;
  if exists (select 1 from public.fee_plan_default_charges c where c.adjustment_id = old.id)
     or exists (select 1 from public.fee_early_discounts d where d.adjustment_id = old.id) then
    raise exception 'This came from a payment plan or an early payment discount. Remove it there, with a reason.';
  end if;
  return coalesce(new, old);
end;
$$;
drop trigger if exists fee_adjustment_guard on public.finance_invoice_adjustments;
create trigger fee_adjustment_guard before update or delete on public.finance_invoice_adjustments
  for each row execute function public.fee_adjustment_guard();

-- ---------------------------------------------------------------------------------------------------------------
-- 5. The policy's plans (the one place the percentages and weeks live)
-- ---------------------------------------------------------------------------------------------------------------

-- week 0 = the first day of term; -1 = the last day of term ("before collecting the report card");
-- n = Friday of week n, where week 1 is the week the term starts in.
create or replace function public.fee_plan_template(p_instalments int)
returns table (seq int, percent numeric, week int, label text)
language sql
immutable
as $$
  select v.seq, v.percent, v.week, v.label from (values
    (2, 1, 55::numeric, 0, 'By the first day'), (2, 2, 45, 5, 'By week 5'),
    (3, 1, 40, 0, 'By the first day'), (3, 2, 30, 4, 'By week 4'), (3, 3, 30, 8, 'By week 8'),
    (4, 1, 30, 0, 'By the first day'), (4, 2, 30, 4, 'By week 4'), (4, 3, 20, 7, 'By week 7'), (4, 4, 20, 10, 'By week 10'),
    (5, 1, 25, 0, 'By the first day'), (5, 2, 20, 4, 'By week 4'), (5, 3, 20, 7, 'By week 7'), (5, 4, 20, 10, 'By week 10'),
    (5, 5, 15, -1, 'Before collecting the report card')
  ) v(n, seq, percent, week, label)
  where v.n = p_instalments
  order by v.seq;
$$;

create or replace function public.fee_plan_due_date(p_starts date, p_ends date, p_week int)
returns date
language sql
immutable
as $$
  select case
    when p_week = 0 then p_starts
    when p_week = -1 then p_ends
    else (p_starts - (extract(isodow from p_starts)::int - 1)) + 7 * (p_week - 1) + 4
  end;
$$;

create or replace function public.fee_lagos_today()
returns date
language sql
stable
as $$ select (now() at time zone 'Africa/Lagos')::date; $$;

create or replace function public.fee_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$ select coalesce((select nullif(btrim(full_name), '') from public.profiles where id = auth.uid()), (select email from public.profiles where id = auth.uid()), 'Someone'); $$;

-- Tell the parents who pay this invoice (never the pupil): bell + the usual notification email.
create or replace function public.fee_notify_parents(p_invoice uuid, p_kind text, p_title text, p_body text, p_ref uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.notifications (user_id, student_id, kind, title, body, link, ref_id)
  select gul.user_id, i.student_id, p_kind, left(p_title, 200), left(p_body, 500),
         '/portal/billing' || case when i.student_id is not null then '?student_id=' || i.student_id::text else '' end,
         p_ref
  from public.finance_invoices i
  join public.guardian_user_links gul on gul.guardian_id = i.bill_to_guardian_id
  where i.id = p_invoice and gul.user_id is not null;
exception when others then
  raise warning 'fee_notify_parents failed: %', sqlerrm;
end;
$$;

create or replace function public.fee_log(p_invoice uuid, p_plan uuid, p_action text, p_detail jsonb)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.fee_plan_events (invoice_id, plan_id, action, detail, done_by, done_by_name)
  values (p_invoice, p_plan, p_action, coalesce(p_detail, '{}'::jsonb), auth.uid(), public.fee_actor_name());
$$;

revoke all on function public.fee_plan_template(int) from public, anon;
grant execute on function public.fee_plan_template(int) to authenticated;
revoke all on function public.fee_plan_due_date(date, date, int) from public, anon;
grant execute on function public.fee_plan_due_date(date, date, int) to authenticated;
revoke all on function public.fee_lagos_today() from public, anon;
grant execute on function public.fee_lagos_today() to authenticated;
revoke all on function public.fee_actor_name() from public, anon, authenticated;
revoke all on function public.fee_notify_parents(uuid, text, text, text, uuid) from public, anon, authenticated;
revoke all on function public.fee_log(uuid, uuid, text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Choosing a plan
-- ---------------------------------------------------------------------------------------------------------------

-- What each payment would be. Admins, or the parent who pays the invoice.
create or replace function public.preview_payment_plan(p_invoice uuid, p_instalments int)
returns table (seq int, percent numeric, amount numeric, due_date date, label text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_total numeric; v_status text; v_starts date; v_ends date; v_sum numeric := 0; r record; v_count int;
begin
  if not (coalesce(public.is_admin(), false) or public.fee_parent_owns_invoice(p_invoice)) then
    raise exception 'You can only see plans for your own invoices.';
  end if;
  if p_instalments is null or p_instalments not between 2 and 5 then
    raise exception 'Choose 2, 3, 4 or 5 payments.';
  end if;
  select b.invoice_total, b.status::text, t.starts_on, t.ends_on
    into v_total, v_status, v_starts, v_ends
  from public.finance_invoice_balances b
  left join public.academic_terms t on t.id = b.academic_term_id
  where b.invoice_id = p_invoice;
  if not found then raise exception 'Invoice not found.'; end if;
  if v_status = 'void' then raise exception 'This invoice has been cancelled.'; end if;
  if v_starts is null or v_ends is null then
    raise exception 'The term for this invoice has no start and end dates yet. Set them under Fee setup > Academic years.';
  end if;
  if coalesce(v_total, 0) <= 0 then raise exception 'There is nothing to pay on this invoice.'; end if;
  select count(*) into v_count from public.fee_plan_template(p_instalments);
  for r in select * from public.fee_plan_template(p_instalments) loop
    seq := r.seq; percent := r.percent; label := r.label;
    due_date := public.fee_plan_due_date(v_starts, v_ends, r.week);
    if r.seq = v_count then amount := v_total - v_sum;
    else amount := round(v_total * r.percent / 100, 2); v_sum := v_sum + amount; end if;
    return next;
  end loop;
end;
$$;
revoke all on function public.preview_payment_plan(uuid, int) from public, anon;
grant execute on function public.preview_payment_plan(uuid, int) to authenticated;

create or replace function public.create_payment_plan(p_invoice uuid, p_instalments int, p_agreed_name text, p_policy_version text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_admin boolean := coalesce(public.is_admin(), false);
  v_parent boolean := public.fee_parent_owns_invoice(p_invoice);
  v_total numeric; v_balance numeric; v_starts date; v_ends date; v_status text;
  v_plan uuid; v_name text := btrim(coalesce(p_agreed_name, ''));
begin
  if not (v_admin or v_parent) then raise exception 'You can only set up a plan for your own invoice.'; end if;
  if length(v_name) < 3 then
    raise exception '%', case when v_admin then 'Type the name of the parent who signed the agreement.' else 'Type your full name to agree.' end;
  end if;
  if coalesce(btrim(p_policy_version), '') = '' then raise exception 'Policy version is missing.'; end if;

  -- Lock the invoice so two people can't make two plans at once.
  perform 1 from public.finance_invoices where id = p_invoice for update;
  select b.invoice_total, b.balance, b.status::text, t.starts_on, t.ends_on
    into v_total, v_balance, v_status, v_starts, v_ends
  from public.finance_invoice_balances b
  left join public.academic_terms t on t.id = b.academic_term_id
  where b.invoice_id = p_invoice;
  if not found then raise exception 'Invoice not found.'; end if;
  if v_status = 'void' then raise exception 'This invoice has been cancelled.'; end if;
  if coalesce(v_balance, 0) <= 0 then raise exception 'This invoice is already paid.'; end if;
  if exists (select 1 from public.fee_payment_plans where invoice_id = p_invoice and status = 'active') then
    raise exception 'This invoice already has a payment plan.';
  end if;
  if not v_admin and (v_starts is null or public.fee_lagos_today() > v_starts) then
    raise exception 'Plans can be chosen on the portal up to the first day of term. Please contact the school office.';
  end if;

  insert into public.fee_payment_plans (invoice_id, instalments, plan_total, agreed_via, agreed_name, agreed_by,
                                        policy_version, recorded_by, recorded_by_name)
  values (p_invoice, p_instalments, v_total, case when v_admin then 'paper' else 'portal' end, v_name,
          case when v_admin then null else auth.uid() end, btrim(p_policy_version), auth.uid(), public.fee_actor_name())
  returning id into v_plan;

  insert into public.fee_payment_plan_instalments (plan_id, seq, percent, amount, due_date, due_label)
  select v_plan, p.seq, p.percent, p.amount, p.due_date, p.label from public.preview_payment_plan(p_invoice, p_instalments) p;

  perform public.fee_log(p_invoice, v_plan, 'plan_created',
    jsonb_build_object('instalments', p_instalments, 'plan_total', v_total, 'via', case when v_admin then 'paper' else 'portal' end, 'agreed_name', v_name, 'policy_version', btrim(p_policy_version)));
  if v_admin then
    perform public.fee_notify_parents(p_invoice, 'fee_plan', 'Payment plan set up',
      p_instalments || ' payments agreed for this term''s fees. Open Fees & billing to see the amounts and dates.', v_plan);
  end if;
  return v_plan;
end;
$$;
revoke all on function public.create_payment_plan(uuid, int, text, text) from public, anon;
grant execute on function public.create_payment_plan(uuid, int, text, text) to authenticated;

create or replace function public.cancel_payment_plan(p_plan uuid, p_reason text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_invoice uuid; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can cancel a payment plan.'; end if;
  if p_reason is null or p_reason not in ('paid_in_full', 'wrong_plan', 'parent_request', 'invoice_changed', 'other') then
    raise exception 'Choose a reason from the list.';
  end if;
  if p_reason = 'other' and v_note is null then raise exception 'Type the reason.'; end if;
  update public.fee_payment_plans
     set status = 'cancelled', cancelled_at = now(), cancelled_by = auth.uid(), cancelled_by_name = public.fee_actor_name(),
         cancel_reason = p_reason, cancel_note = v_note
   where id = p_plan and status = 'active'
  returning invoice_id into v_invoice;
  if v_invoice is null then raise exception 'This plan is not active.'; end if;
  perform public.fee_log(v_invoice, p_plan, 'plan_cancelled', jsonb_build_object('reason', p_reason, 'note', v_note));
end;
$$;
revoke all on function public.cancel_payment_plan(uuid, text, text) from public, anon;
grant execute on function public.cancel_payment_plan(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Where each payment stands
-- ---------------------------------------------------------------------------------------------------------------

-- One row per payment of the invoice's active plan. "due_so_far" = this and earlier payments plus default fees
-- added for earlier missed payments; a payment is met when the money paid on the invoice reaches it.
create or replace function public.payment_plan_status(p_invoice uuid)
returns table (
  plan_id uuid, instalment_id uuid, seq int, percent numeric, amount numeric, due_date date, due_label text,
  due_so_far numeric, paid_towards numeric, state text, default_status text, default_amount numeric
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare v_paid numeric; v_today date := public.fee_lagos_today(); v_prev numeric := 0; v_fees numeric := 0; r record;
begin
  if not (coalesce(public.is_admin(), false) or public.fee_parent_owns_invoice(p_invoice)) then
    raise exception 'You can only see plans for your own invoices.';
  end if;
  select coalesce(b.allocated_total, 0) into v_paid from public.finance_invoice_balances b where b.invoice_id = p_invoice;
  for r in
    select i.*, p.id as pid, c.status as cstatus, c.amount as camount
    from public.fee_payment_plans p
    join public.fee_payment_plan_instalments i on i.plan_id = p.id
    left join public.fee_plan_default_charges c on c.instalment_id = i.id
    where p.invoice_id = p_invoice and p.status = 'active'
    order by i.seq
  loop
    plan_id := r.pid; instalment_id := r.id; seq := r.seq; percent := r.percent; amount := r.amount;
    due_date := r.due_date; due_label := r.due_label;
    due_so_far := v_prev + r.amount + v_fees;
    paid_towards := greatest(0, least(r.amount, coalesce(v_paid, 0) - v_prev - v_fees));
    state := case
      when coalesce(v_paid, 0) >= due_so_far then 'paid'
      when r.due_date < v_today then 'missed'
      when r.due_date <= v_today + 7 then 'due_soon'
      else 'upcoming' end;
    default_status := r.cstatus;
    default_amount := case when r.cstatus = 'charged' then r.camount end;
    return next;
    v_prev := v_prev + r.amount;
    if r.cstatus = 'charged' then v_fees := v_fees + r.camount; end if;
  end loop;
end;
$$;
revoke all on function public.payment_plan_status(uuid) from public, anon;
grant execute on function public.payment_plan_status(uuid) to authenticated;

-- Missed payments still waiting for an admin to add the default fee or waive it. Admins only.
create or replace function public.fee_plan_missed()
returns table (
  instalment_id uuid, plan_id uuid, invoice_id uuid, invoice_no text, student_id uuid, guardian_id uuid,
  seq int, instalments int, due_date date, due_so_far numeric, paid numeric, default_fee numeric
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare p record; s record;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can see missed payments.'; end if;
  for p in
    select distinct fp.id, fp.invoice_id, fp.instalments, fp.plan_total, b.invoice_no, b.student_id, b.bill_to_guardian_id, b.allocated_total, b.status
    from public.fee_payment_plans fp
    join public.fee_payment_plan_instalments i on i.plan_id = fp.id
    join public.finance_invoice_balances b on b.invoice_id = fp.invoice_id
    where fp.status = 'active' and i.due_date < public.fee_lagos_today() and b.status::text <> 'void'
  loop
    for s in select * from public.payment_plan_status(p.invoice_id) loop
      if s.state = 'missed' and s.default_status is null then
        instalment_id := s.instalment_id; plan_id := p.id; invoice_id := p.invoice_id; invoice_no := p.invoice_no;
        student_id := p.student_id; guardian_id := p.bill_to_guardian_id; seq := s.seq; instalments := p.instalments;
        due_date := s.due_date; due_so_far := s.due_so_far; paid := p.allocated_total;
        default_fee := greatest(2500, round(p.plan_total * 0.03, 2));
        return next;
      end if;
    end loop;
  end loop;
end;
$$;
revoke all on function public.fee_plan_missed() from public, anon;
grant execute on function public.fee_plan_missed() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 8. Default fees
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.charge_plan_default(p_instalment uuid)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_plan public.fee_payment_plans; v_inst public.fee_payment_plan_instalments; v_state text;
  v_fee numeric; v_adj uuid; v_charge uuid;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can add a default fee.'; end if;
  select * into v_inst from public.fee_payment_plan_instalments where id = p_instalment;
  if not found then raise exception 'Payment not found.'; end if;
  select * into v_plan from public.fee_payment_plans where id = v_inst.plan_id for update;
  if v_plan.status <> 'active' then raise exception 'This plan has been cancelled.'; end if;
  if exists (select 1 from public.fee_plan_default_charges where instalment_id = p_instalment) then
    raise exception 'A decision has already been made for this payment.';
  end if;
  select s.state into v_state from public.payment_plan_status(v_plan.invoice_id) s where s.instalment_id = p_instalment;
  if v_state is distinct from 'missed' then
    raise exception 'This payment is not missed (it is paid or not yet due). Refresh the page.';
  end if;
  v_fee := greatest(2500, round(v_plan.plan_total * 0.03, 2));
  perform set_config('app.fee_plan_change', 'on', true);
  insert into public.finance_invoice_adjustments (invoice_id, type, amount, notes)
  values (v_plan.invoice_id, 'penalty', v_fee,
          'Default fee: payment ' || v_inst.seq || ' of ' || v_plan.instalments || ' (due ' || to_char(v_inst.due_date, 'FMDD Mon YYYY') || ') was missed')
  returning id into v_adj;
  insert into public.fee_plan_default_charges (instalment_id, invoice_id, status, amount, adjustment_id, decided_by, decided_by_name)
  values (p_instalment, v_plan.invoice_id, 'charged', v_fee, v_adj, auth.uid(), public.fee_actor_name())
  returning id into v_charge;
  perform set_config('app.fee_plan_change', 'off', true);
  perform public.fee_log(v_plan.invoice_id, v_plan.id, 'default_charged',
    jsonb_build_object('seq', v_inst.seq, 'due_date', v_inst.due_date, 'amount', v_fee));
  perform public.fee_notify_parents(v_plan.invoice_id, 'fee_default', 'A fee payment was missed',
    'Payment ' || v_inst.seq || ' of your payment plan was due on ' || to_char(v_inst.due_date, 'FMDD Mon YYYY')
    || '. A default fee has been added, as set out in the school policy. Open Fees & billing for your letter and what to pay.', v_charge);
  return v_charge;
end;
$$;
revoke all on function public.charge_plan_default(uuid) from public, anon;
grant execute on function public.charge_plan_default(uuid) to authenticated;

create or replace function public.waive_plan_default(p_instalment uuid, p_reason text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_plan public.fee_payment_plans; v_inst public.fee_payment_plan_instalments; v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can waive a default fee.'; end if;
  if p_reason is null or p_reason not in ('paid_not_recorded', 'agreed_extension', 'hardship', 'other') then
    raise exception 'Choose a reason from the list.';
  end if;
  if p_reason = 'other' and v_note is null then raise exception 'Type the reason.'; end if;
  select * into v_inst from public.fee_payment_plan_instalments where id = p_instalment;
  if not found then raise exception 'Payment not found.'; end if;
  select * into v_plan from public.fee_payment_plans where id = v_inst.plan_id for update;
  if exists (select 1 from public.fee_plan_default_charges where instalment_id = p_instalment) then
    raise exception 'A decision has already been made for this payment.';
  end if;
  insert into public.fee_plan_default_charges (instalment_id, invoice_id, status, amount, reason, note, decided_by, decided_by_name)
  values (p_instalment, v_plan.invoice_id, 'waived', 0, p_reason, v_note, auth.uid(), public.fee_actor_name());
  perform public.fee_log(v_plan.invoice_id, v_plan.id, 'default_waived', jsonb_build_object('seq', v_inst.seq, 'reason', p_reason, 'note', v_note));
end;
$$;
revoke all on function public.waive_plan_default(uuid, text, text) from public, anon;
grant execute on function public.waive_plan_default(uuid, text, text) to authenticated;

create or replace function public.remove_plan_default(p_charge uuid, p_reason text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_c public.fee_plan_default_charges; v_note text := nullif(btrim(coalesce(p_note, '')), ''); v_plan uuid;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can remove a default fee.'; end if;
  if p_reason is null or p_reason not in ('paid_not_recorded', 'agreed_extension', 'hardship', 'charged_by_mistake', 'other') then
    raise exception 'Choose a reason from the list.';
  end if;
  if p_reason = 'other' and v_note is null then raise exception 'Type the reason.'; end if;
  select * into v_c from public.fee_plan_default_charges where id = p_charge for update;
  if not found or v_c.status <> 'charged' then raise exception 'This default fee is not charged.'; end if;
  perform set_config('app.fee_plan_change', 'on', true);
  update public.fee_plan_default_charges
     set status = 'removed', adjustment_id = null, reason = p_reason, note = v_note, removed_at = now(), removed_by_name = public.fee_actor_name()
   where id = p_charge;
  delete from public.finance_invoice_adjustments where id = v_c.adjustment_id;
  perform set_config('app.fee_plan_change', 'off', true);
  select plan_id into v_plan from public.fee_payment_plan_instalments where id = v_c.instalment_id;
  perform public.fee_log(v_c.invoice_id, v_plan, 'default_removed', jsonb_build_object('amount', v_c.amount, 'reason', p_reason, 'note', v_note));
end;
$$;
revoke all on function public.remove_plan_default(uuid, text, text) from public, anon;
grant execute on function public.remove_plan_default(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 9. Early payment discounts (tuition only)
-- ---------------------------------------------------------------------------------------------------------------

-- For each option: the percentage, the discount on this invoice's tuition, the date the money had to arrive by,
-- how much had arrived by then, and whether the condition is met.
create or replace function public.early_discount_options(p_invoice uuid)
returns table (option text, percent numeric, tuition_total numeric, amount numeric, deadline date, paid_by_deadline numeric, met boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare v_total numeric; v_starts date; v_tuition numeric; r record;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can give discounts.'; end if;
  select b.invoice_total, t.starts_on into v_total, v_starts
  from public.finance_invoice_balances b left join public.academic_terms t on t.id = b.academic_term_id
  where b.invoice_id = p_invoice;
  select coalesce(sum(ii.quantity * ii.unit_amount), 0) into v_tuition
  from public.finance_invoice_items ii join public.revenue_categories rc on rc.id = ii.revenue_category_id
  where ii.invoice_id = p_invoice and rc.is_tuition;
  for r in select * from (values ('two_sessions', 15::numeric, 0), ('one_session', 10, 0), ('one_term', 7, 0), ('two_weeks', 5, 14)) v(o, pct, days) loop
    option := r.o; percent := r.pct; tuition_total := v_tuition;
    amount := round(v_tuition * r.pct / 100, 2);
    deadline := case when v_starts is null then null else v_starts - r.days end;
    select coalesce(sum(pa.amount), 0) into paid_by_deadline
    from public.finance_payment_allocations pa join public.finance_payment_transactions pt on pt.id = pa.payment_transaction_id
    where pa.invoice_id = p_invoice and pt.status = 'posted'
      and deadline is not null and (pt.paid_at at time zone 'Africa/Lagos')::date < case when r.days = 0 then deadline else deadline + 1 end;
    met := amount > 0 and deadline is not null and paid_by_deadline >= v_total - amount;
    return next;
  end loop;
end;
$$;
revoke all on function public.early_discount_options(uuid) from public, anon;
grant execute on function public.early_discount_options(uuid) to authenticated;

create or replace function public.apply_early_discount(p_invoice uuid, p_option text, p_note text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare o record; v_adj uuid; v_id uuid; v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_label text := case p_option when 'two_sessions' then 'two sessions in advance' when 'one_session' then 'one session in advance'
                                when 'one_term' then 'one term in advance' when 'two_weeks' then 'two weeks before the term' end;
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can give discounts.'; end if;
  if v_label is null then raise exception 'Choose an option from the list.'; end if;
  perform 1 from public.finance_invoices where id = p_invoice for update;
  if exists (select 1 from public.finance_invoices where id = p_invoice and status::text = 'void') then raise exception 'This invoice has been cancelled.'; end if;
  if exists (select 1 from public.fee_early_discounts where invoice_id = p_invoice and status = 'applied') then
    raise exception 'This invoice already has an early payment discount.';
  end if;
  if exists (select 1 from public.fee_payment_plans where invoice_id = p_invoice and status = 'active') then
    raise exception 'Early payment discounts are for paying in full, and this invoice is on a payment plan.';
  end if;
  select * into o from public.early_discount_options(p_invoice) x where x.option = p_option;
  if coalesce(o.tuition_total, 0) <= 0 then
    raise exception 'No tuition on this invoice. Mark which fee types are tuition under Fee setup > Revenue categories.';
  end if;
  if not o.met then
    raise exception 'Not paid in full in time: NGN % had to arrive by %, and NGN % had.',
      to_char((select b.invoice_total from public.finance_invoice_balances b where b.invoice_id = p_invoice) - o.amount, 'FM999,999,990.00'),
      to_char(o.deadline, 'FMDD Mon YYYY'), to_char(o.paid_by_deadline, 'FM999,999,990.00');
  end if;
  if p_option <> 'two_weeks' and v_note is null then
    raise exception 'Say which payment this was (for example "paid the whole 2026/27 session on 1 Aug").';
  end if;
  perform set_config('app.fee_plan_change', 'on', true);
  insert into public.finance_invoice_adjustments (invoice_id, type, amount, notes)
  values (p_invoice, 'discount', o.amount, 'Early payment discount: ' || o.percent || '% of tuition, paid ' || v_label)
  returning id into v_adj;
  insert into public.fee_early_discounts (invoice_id, option, percent, tuition_total, amount, adjustment_id, note, applied_by, applied_by_name)
  values (p_invoice, p_option, o.percent, o.tuition_total, o.amount, v_adj, v_note, auth.uid(), public.fee_actor_name())
  returning id into v_id;
  perform set_config('app.fee_plan_change', 'off', true);
  perform public.fee_log(p_invoice, null, 'discount_applied', jsonb_build_object('option', p_option, 'percent', o.percent, 'amount', o.amount, 'note', v_note));
  return v_id;
end;
$$;
revoke all on function public.apply_early_discount(uuid, text, text) from public, anon;
grant execute on function public.apply_early_discount(uuid, text, text) to authenticated;

create or replace function public.remove_early_discount(p_discount uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare d public.fee_early_discounts; v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not coalesce(public.is_admin(), false) then raise exception 'Only admins can remove a discount.'; end if;
  if v_reason is null then raise exception 'Say why the discount is being removed.'; end if;
  select * into d from public.fee_early_discounts where id = p_discount for update;
  if not found or d.status <> 'applied' then raise exception 'This discount is not applied.'; end if;
  perform set_config('app.fee_plan_change', 'on', true);
  update public.fee_early_discounts
     set status = 'removed', adjustment_id = null, removed_at = now(), removed_by_name = public.fee_actor_name(), remove_reason = v_reason
   where id = p_discount;
  delete from public.finance_invoice_adjustments where id = d.adjustment_id;
  perform set_config('app.fee_plan_change', 'off', true);
  perform public.fee_log(d.invoice_id, null, 'discount_removed', jsonb_build_object('amount', d.amount, 'reason', v_reason));
end;
$$;
revoke all on function public.remove_early_discount(uuid, text) from public, anon;
grant execute on function public.remove_early_discount(uuid, text) to authenticated;


-- ===== From migrations/20261123_discipline_ladder.sql =====
-- Discipline ladder (school policy "When a rule is broken", families policy section discipline-ladder).
-- Run after 20261122_payment_plans.sql. Safe to run more than once.
--
-- Decisions (23 Nov 2026, the user):
--   * The count is per pupil and per rule, and never starts again (whole time at the school).
--   * Staff pick a rule from a list; admins can add rules and retire them.
--   * Parents are told every time (portal + email), with nothing about discipline on a phone's lock screen.
--   * The 4th time (and later) waits for an admin to record the disciplinary committee's decision.
--
-- What changes:
--   1. discipline_rules: the list staff pick from, with how the ladder applies to each rule.
--   2. welfare_discipline_records gets rule, which time, step, correction, statement and committee decision.
--      Old records (no rule) stay as they are and don't count on the ladder.
--   3. All writes go through functions; staff can no longer insert, edit or delete rows directly.
--      A record made in error is withdrawn with a reason: it moves to welfare_discipline_withdrawn (kept, not lost),
--      so it stops counting everywhere (ladder, welfare score sheet, report cards, management pack) at once.
--   4. discipline_events: who did what to each record.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Rules
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.discipline_rules (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 3 and 80),
  description text check (description is null or length(description) <= 300),
  -- steps: the usual ladder. useful_work_first: useful work from the 1st time (taking what isn't yours).
  -- committee: straight to the disciplinary committee (behaviour outside school in uniform: suspension or expulsion
  -- are possible, so the committee decides).
  ladder text not null default 'steps' check (ladder in ('steps', 'useful_work_first', 'committee')),
  active boolean not null default true,
  position int not null default 100,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  updated_at timestamptz not null default now()
);

create unique index if not exists discipline_rules_name_key on public.discipline_rules (lower(btrim(name)));

insert into public.discipline_rules (name, description, ladder, position)
values
  ('Lateness', 'Arriving after 7:45 am.', 'steps', 10),
  ('Absence without permission', 'Missing school or a lesson without written permission from the head teacher.', 'steps', 20),
  ('Taking what isn''t theirs', 'Taking anything that belongs to someone else.', 'useful_work_first', 30),
  ('Unkind words or bad manners', 'Not speaking to others with a kind tone and good manners.', 'steps', 40),
  ('Language rule', 'Not using English in class (other languages only in their own lessons).', 'steps', 50),
  ('Uniform and appearance', 'Incomplete or wrong uniform, shoes, hair, jewellery or make-up.', 'steps', 60),
  ('Noise during lessons', 'Making noise during lessons or official hours.', 'steps', 70),
  ('Fighting', 'Fighting or hurting another learner.', 'steps', 80),
  ('Behaviour outside school in uniform', 'Playing cards, ludo or draughts in public, fighting in the street or hawking while in uniform.', 'committee', 90),
  ('Other', 'Anything else against the school rules. Say what happened in the notes.', 'steps', 999)
on conflict do nothing;

alter table public.discipline_rules enable row level security;

drop policy if exists discipline_rules_read on public.discipline_rules;
create policy discipline_rules_read on public.discipline_rules
  for select to authenticated
  using (true);

drop policy if exists discipline_rules_admin_insert on public.discipline_rules;
create policy discipline_rules_admin_insert on public.discipline_rules
  for insert to authenticated
  with check (coalesce(public.is_admin(), false));

drop policy if exists discipline_rules_admin_update on public.discipline_rules;
create policy discipline_rules_admin_update on public.discipline_rules
  for update to authenticated
  using (coalesce(public.is_admin(), false))
  with check (coalesce(public.is_admin(), false));

revoke all on public.discipline_rules from anon;
revoke delete, truncate on public.discipline_rules from authenticated;
grant select, insert, update on public.discipline_rules to authenticated;

drop trigger if exists discipline_rules_set_updated_at on public.discipline_rules;
create trigger discipline_rules_set_updated_at
  before update on public.discipline_rules
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Records: the ladder columns
-- ---------------------------------------------------------------------------------------------------------------

alter table public.welfare_discipline_records
  add column if not exists rule_id uuid references public.discipline_rules(id) on delete restrict,
  add column if not exists occurrence int check (occurrence is null or occurrence >= 1),
  add column if not exists step int check (step is null or step between 1 and 4),
  add column if not exists correction text check (correction is null or correction in (
    'read_and_warn', 'useful_work', 'supervised_reflection', 'lose_break', 'spoken_promise', 'three_days_counselling_statement'
  )),
  add column if not exists statement text check (statement is null or length(statement) <= 4000),
  add column if not exists committee_outcome text check (committee_outcome is null or committee_outcome in (
    'environment_team', 'counsellor', 'other'
  )),
  add column if not exists committee_days int check (committee_days is null or committee_days between 1 and 10),
  add column if not exists pupil_explanation text check (pupil_explanation is null or length(pupil_explanation) <= 2000),
  add column if not exists committee_note text check (committee_note is null or length(committee_note) <= 2000),
  add column if not exists parent_meeting_on date,
  add column if not exists committee_decided_at timestamptz,
  add column if not exists committee_decided_by uuid references auth.users(id) on delete set null,
  add column if not exists reported_by_name text;

create index if not exists welfare_discipline_student_rule_idx
  on public.welfare_discipline_records (student_id, rule_id) where rule_id is not null;
create index if not exists welfare_discipline_committee_idx
  on public.welfare_discipline_records (occurred_at) where step = 4 and committee_decided_at is null;

-- Writes only through the functions below.
drop policy if exists welfare_discipline_staff_all on public.welfare_discipline_records;
drop policy if exists welfare_discipline_staff_select on public.welfare_discipline_records;
create policy welfare_discipline_staff_select on public.welfare_discipline_records
  for select to authenticated
  using (coalesce(public.is_staff(), false));

revoke all on public.welfare_discipline_records from anon;
revoke insert, update, delete, truncate on public.welfare_discipline_records from authenticated;
grant select on public.welfare_discipline_records to authenticated;

-- Withdrawn records: the whole row as it was, with why and by whom. Admins only.
create table if not exists public.welfare_discipline_withdrawn (
  id uuid primary key,
  student_id uuid not null references public.students(id) on delete cascade,
  rule_id uuid references public.discipline_rules(id) on delete set null,
  record jsonb not null,
  reason text not null check (reason in ('recorded_in_error', 'wrong_pupil', 'duplicate', 'other')),
  note text check (note is null or length(note) <= 500),
  withdrawn_at timestamptz not null default now(),
  withdrawn_by uuid references auth.users(id) on delete set null,
  withdrawn_by_name text
);

alter table public.welfare_discipline_withdrawn enable row level security;
drop policy if exists welfare_discipline_withdrawn_admin_select on public.welfare_discipline_withdrawn;
create policy welfare_discipline_withdrawn_admin_select on public.welfare_discipline_withdrawn
  for select to authenticated
  using (coalesce(public.is_admin(), false));
revoke all on public.welfare_discipline_withdrawn from anon;
revoke insert, update, delete, truncate on public.welfare_discipline_withdrawn from authenticated;
grant select on public.welfare_discipline_withdrawn to authenticated;

-- Who did what. record_id is not a foreign key: the log outlives a withdrawn record.
create table if not exists public.discipline_events (
  id uuid primary key default gen_random_uuid(),
  record_id uuid not null,
  student_id uuid references public.students(id) on delete cascade,
  action text not null check (action in ('recorded', 'statement', 'committee', 'withdrawn')),
  detail jsonb not null default '{}'::jsonb,
  done_at timestamptz not null default now(),
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text
);
create index if not exists discipline_events_record_idx on public.discipline_events (record_id, done_at);

alter table public.discipline_events enable row level security;
drop policy if exists discipline_events_staff_select on public.discipline_events;
create policy discipline_events_staff_select on public.discipline_events
  for select to authenticated
  using (coalesce(public.is_staff(), false));
revoke all on public.discipline_events from anon;
revoke insert, update, delete, truncate on public.discipline_events from authenticated;
grant select on public.discipline_events to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Helpers
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.discipline_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(p.full_name), ''), p.email, 'Staff')
  from public.profiles p where p.id = auth.uid();
$$;

-- Parents only (pupils read their own records on the portal but aren't sent an alert). The words are the same for
-- every case and say nothing about what happened: they show on phone lock screens.
create or replace function public.discipline_notify_parents(p_student uuid, p_kind text, p_title text, p_body text, p_ref uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.notifications (user_id, student_id, kind, title, body, link, ref_id)
  select distinct gul.user_id, p_student, p_kind, left(p_title, 200), left(p_body, 500),
         '/portal/discipline?student_id=' || p_student::text, p_ref
  from public.student_guardians sg
  join public.guardian_user_links gul on gul.guardian_id = sg.guardian_id
  where sg.student_id = p_student and gul.user_id is not null;
exception when others then
  raise warning 'discipline_notify_parents failed: %', sqlerrm;
end;
$$;

create or replace function public.discipline_log(p_record uuid, p_student uuid, p_action text, p_detail jsonb)
returns void
language sql
security definer
set search_path = public
as $$
  insert into public.discipline_events (record_id, student_id, action, detail, done_by, done_by_name)
  values (p_record, p_student, p_action, coalesce(p_detail, '{}'::jsonb), auth.uid(), public.discipline_actor_name());
$$;

revoke all on function public.discipline_actor_name() from public, anon, authenticated;
revoke all on function public.discipline_notify_parents(uuid, text, text, text, uuid) from public, anon, authenticated;
revoke all on function public.discipline_log(uuid, uuid, text, jsonb) from public, anon, authenticated;

-- Which time this would be for a pupil and rule, and so which step and corrections apply. Staff only.
create or replace function public.discipline_next_step(p_student uuid, p_rule uuid)
returns table (occurrence int, step int, ladder text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_ladder text;
  v_count int;
begin
  if not coalesce(public.is_staff(), false) then
    raise exception 'Only school staff can do this.';
  end if;
  select r.ladder into v_ladder from public.discipline_rules r where r.id = p_rule;
  if v_ladder is null then
    raise exception 'Choose a rule from the list.';
  end if;
  select count(*) into v_count
  from public.welfare_discipline_records d
  where d.student_id = p_student and d.rule_id = p_rule;
  occurrence := v_count + 1;
  step := case when v_ladder = 'committee' then 4 else least(v_count + 1, 4) end;
  ladder := v_ladder;
  return next;
end;
$$;

revoke all on function public.discipline_next_step(uuid, uuid) from public, anon;
grant execute on function public.discipline_next_step(uuid, uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Recording a case
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.record_discipline_case(
  p_student uuid,
  p_rule uuid,
  p_occurred_on date,
  p_description text,
  p_severity int,
  p_correction text,
  p_statement text default null
)
returns table (record_id uuid, occurrence int, step int)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rule public.discipline_rules%rowtype;
  v_today date := (now() at time zone 'Africa/Lagos')::date;
  v_count int;
  v_step int;
  v_allowed text[];
  v_term uuid;
  v_year uuid;
  v_id uuid;
  v_first text;
begin
  if not coalesce(public.is_staff(), false) then
    raise exception 'Only school staff can record discipline cases.';
  end if;
  if p_student is null or not exists (select 1 from public.students s where s.id = p_student) then
    raise exception 'Choose a learner.';
  end if;
  select * into v_rule from public.discipline_rules r where r.id = p_rule;
  if v_rule.id is null then
    raise exception 'Choose a rule from the list.';
  end if;
  if not v_rule.active then
    raise exception 'That rule is no longer in use. Choose another.';
  end if;
  if p_occurred_on is null or p_occurred_on > v_today or p_occurred_on < v_today - 120 then
    raise exception 'The day it happened must be today or in the last 120 days.';
  end if;
  if length(btrim(coalesce(p_description, ''))) < 3 then
    raise exception 'Say briefly what happened.';
  end if;
  if length(p_description) > 2000 then
    raise exception 'What happened is too long (2,000 characters at most).';
  end if;
  if p_severity is null or p_severity not between 1 and 5 then
    raise exception 'Seriousness must be between 1 and 5.';
  end if;

  -- One case at a time per pupil and rule, so two staff recording at once can't both get the same step.
  perform pg_advisory_xact_lock(hashtextextended(p_student::text || ':' || p_rule::text, 0));

  select count(*) into v_count
  from public.welfare_discipline_records d
  where d.student_id = p_student and d.rule_id = p_rule;
  v_step := case when v_rule.ladder = 'committee' then 4 else least(v_count + 1, 4) end;

  v_allowed := case
    when v_step = 1 and v_rule.ladder = 'useful_work_first' then array['useful_work']
    when v_step = 1 then array['read_and_warn']
    when v_step = 2 then array['useful_work', 'supervised_reflection', 'lose_break', 'spoken_promise']
    when v_step = 3 then array['three_days_counselling_statement']
    else array[]::text[]
  end;
  if v_step = 4 then
    if p_correction is not null and p_correction <> '' then
      raise exception 'The disciplinary committee decides the correction from the 4th time. Leave it for an admin to record.';
    end if;
  elsif p_correction is null or not (p_correction = any(v_allowed)) then
    raise exception 'Choose a correction the policy allows for the % time.',
      case v_step when 1 then '1st' when 2 then '2nd' else '3rd' end;
  end if;
  if p_statement is not null and length(p_statement) > 4000 then
    raise exception 'The written statement is too long (4,000 characters at most).';
  end if;

  -- The term (and year) the day falls in.
  select t.id, t.academic_year_id into v_term, v_year
  from public.academic_terms t
  where t.starts_on is not null and t.ends_on is not null and p_occurred_on between t.starts_on and t.ends_on
  order by t.starts_on desc
  limit 1;

  insert into public.welfare_discipline_records (
    student_id, academic_year_id, academic_term_id, category, description, severity, sanction,
    reported_by, reported_by_name, occurred_at, rule_id, occurrence, step, correction, statement
  ) values (
    p_student, v_year, v_term, v_rule.name, btrim(p_description), p_severity, null,
    auth.uid(), public.discipline_actor_name(),
    -- Mid-morning Lagos time on that day, so it counts in the right week on the welfare score sheet.
    (p_occurred_on::timestamp + time '10:00') at time zone 'Africa/Lagos',
    p_rule, v_count + 1, v_step, nullif(p_correction, ''), nullif(btrim(coalesce(p_statement, '')), '')
  )
  returning id into v_id;

  perform public.discipline_log(v_id, p_student, 'recorded',
    jsonb_build_object('rule', v_rule.name, 'occurrence', v_count + 1, 'step', v_step, 'correction', p_correction));

  select s.first_name into v_first from public.students s where s.id = p_student;
  perform public.discipline_notify_parents(p_student, 'discipline',
    'A note from school about ' || coalesce(v_first, 'your child'),
    'Open Discipline on the portal to read it.', v_id);

  record_id := v_id;
  occurrence := v_count + 1;
  step := v_step;
  return next;
end;
$$;

revoke all on function public.record_discipline_case(uuid, uuid, date, text, int, text, text) from public, anon;
grant execute on function public.record_discipline_case(uuid, uuid, date, text, int, text, text) to authenticated;

-- The 3rd-time written statement can be added or corrected later (it is often written after a counselling session).
create or replace function public.save_discipline_statement(p_record uuid, p_statement text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.welfare_discipline_records%rowtype;
begin
  if not coalesce(public.is_staff(), false) then
    raise exception 'Only school staff can do this.';
  end if;
  select * into v_row from public.welfare_discipline_records d where d.id = p_record;
  if v_row.id is null then
    raise exception 'That record was not found.';
  end if;
  if v_row.step is null or v_row.step < 3 then
    raise exception 'A written statement is kept from the 3rd time.';
  end if;
  if length(btrim(coalesce(p_statement, ''))) < 10 then
    raise exception 'Write the statement (why it happened and how the learner will change).';
  end if;
  if length(p_statement) > 4000 then
    raise exception 'The written statement is too long (4,000 characters at most).';
  end if;
  update public.welfare_discipline_records set statement = btrim(p_statement) where id = p_record;
  perform public.discipline_log(p_record, v_row.student_id, 'statement',
    jsonb_build_object('had_one_before', v_row.statement is not null));
end;
$$;

revoke all on function public.save_discipline_statement(uuid, text) from public, anon;
grant execute on function public.save_discipline_statement(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. The disciplinary committee (4th time and later). Admins record the decision; it can be corrected later.
-- The pupil is heard first and what they said is recorded (policy). Environment team: up to 10 school days.
-- Counsellor: the school counsellor, and outside support only with the parent's agreement (in the note).
-- ---------------------------------------------------------------------------------------------------------------

drop function if exists public.record_committee_decision(uuid, text, int, date, text);

create or replace function public.record_committee_decision(
  p_record uuid,
  p_outcome text,
  p_days int,
  p_parent_meeting_on date,
  p_note text,
  p_pupil_explanation text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.welfare_discipline_records%rowtype;
  v_first text;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can record the disciplinary committee''s decision.';
  end if;
  select * into v_row from public.welfare_discipline_records d where d.id = p_record for update;
  if v_row.id is null then
    raise exception 'That record was not found.';
  end if;
  if v_row.step is distinct from 4 then
    raise exception 'The committee decides from the 4th time only.';
  end if;
  if length(btrim(coalesce(p_pupil_explanation, ''))) < 5 then
    raise exception 'Write what the learner said when the committee heard them.';
  end if;
  if length(p_pupil_explanation) > 2000 then
    raise exception 'What the learner said is too long (2,000 characters at most).';
  end if;
  if p_outcome is null or p_outcome not in ('environment_team', 'counsellor', 'other') then
    raise exception 'Choose what the committee decided.';
  end if;
  if p_outcome = 'environment_team' and (p_days is null or p_days not between 1 and 10) then
    raise exception 'Say how many school days with the environment team (1 to 10).';
  end if;
  if p_outcome = 'other' and length(btrim(coalesce(p_note, ''))) < 5 then
    raise exception 'Write what the committee decided.';
  end if;
  if p_parent_meeting_on is null then
    raise exception 'Give the day the parent is invited to the school.';
  end if;
  if p_note is not null and length(p_note) > 2000 then
    raise exception 'The note is too long (2,000 characters at most).';
  end if;

  update public.welfare_discipline_records
  set committee_outcome = p_outcome,
      committee_days = case when p_outcome = 'environment_team' then p_days else null end,
      committee_note = nullif(btrim(coalesce(p_note, '')), ''),
      pupil_explanation = btrim(p_pupil_explanation),
      parent_meeting_on = p_parent_meeting_on,
      committee_decided_at = now(),
      committee_decided_by = auth.uid()
  where id = p_record;

  perform public.discipline_log(p_record, v_row.student_id, 'committee',
    jsonb_build_object('outcome', p_outcome, 'days', p_days, 'parent_meeting_on', p_parent_meeting_on,
                       'changed', v_row.committee_decided_at is not null));

  select s.first_name into v_first from public.students s where s.id = v_row.student_id;
  perform public.discipline_notify_parents(v_row.student_id, 'discipline_committee',
    'Please come to the school about ' || coalesce(v_first, 'your child'),
    'Open Discipline on the portal for the day and details.', p_record);
end;
$$;

revoke all on function public.record_committee_decision(uuid, text, int, date, text, text) from public, anon;
grant execute on function public.record_committee_decision(uuid, text, int, date, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Withdrawing a record made in error
-- ---------------------------------------------------------------------------------------------------------------
-- Admins, or the person who recorded it on the same day (Lagos). The row is kept in welfare_discipline_withdrawn.
-- Later cases already recorded keep the time they were given; the next case counts only what is left.

create or replace function public.withdraw_discipline_record(p_record uuid, p_reason text, p_note text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.welfare_discipline_records%rowtype;
  v_admin boolean := coalesce(public.is_admin(), false);
begin
  if not coalesce(public.is_staff(), false) then
    raise exception 'Only school staff can do this.';
  end if;
  select * into v_row from public.welfare_discipline_records d where d.id = p_record for update;
  if v_row.id is null then
    raise exception 'That record was not found.';
  end if;
  if not v_admin and not (
    v_row.reported_by = auth.uid()
    and (v_row.created_at at time zone 'Africa/Lagos')::date = (now() at time zone 'Africa/Lagos')::date
  ) then
    raise exception 'You can withdraw your own records on the day you made them. Ask an admin for anything else.';
  end if;
  if p_reason is null or p_reason not in ('recorded_in_error', 'wrong_pupil', 'duplicate', 'other') then
    raise exception 'Choose why it is being withdrawn.';
  end if;
  if p_reason = 'other' and length(btrim(coalesce(p_note, ''))) < 5 then
    raise exception 'Say why it is being withdrawn.';
  end if;

  insert into public.welfare_discipline_withdrawn (id, student_id, rule_id, record, reason, note, withdrawn_by, withdrawn_by_name)
  values (v_row.id, v_row.student_id, v_row.rule_id, to_jsonb(v_row), p_reason, nullif(btrim(coalesce(p_note, '')), ''),
          auth.uid(), public.discipline_actor_name());
  delete from public.welfare_discipline_records where id = p_record;

  perform public.discipline_log(p_record, v_row.student_id, 'withdrawn',
    jsonb_build_object('reason', p_reason, 'rule', v_row.category, 'step', v_row.step));
end;
$$;

revoke all on function public.withdraw_discipline_record(uuid, text, text) from public, anon;
grant execute on function public.withdraw_discipline_record(uuid, text, text) to authenticated;


-- ===== From migrations/20261123c_school_office_messages.sql =====
-- Parents can message the school office (23 Nov 2026). Run after 20261123_discipline_ladder.sql. Safe to run twice.
--
-- Decisions (the user): the office is the front desk and admins (admin, super_admin).
--
-- * One "School office" conversation per parent (kind 'office', direct_key 'office:<parent user id>'). Only the
--   parent is a member; office staff read and reply because of their role, so it is a shared inbox.
-- * Front desk gets the chat role 'office': it sees office conversations only (never class spaces or
--   teacher-parent messages) and can't start private messages.
-- * Office staff replies show the person's name and the label "School office". The parent is emailed when the office
--   replies (same rules as other messages: at most one email every 2 hours, skipped if already read).
-- * Unread for office staff: the parent's messages after the later of their own last read and the last office reply,
--   so once one person replies, it stops showing as unread for the others.
-- * Fixes a bug that stopped every message email (teacher-parent messages and class announcements too).
-- * Parents start it; the office can't open one with a parent who hasn't written (admins can still message any
--   parent privately, as before).

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Conversation kind
-- ---------------------------------------------------------------------------------------------------------------

alter table public.chat_conversations drop constraint if exists chat_conversations_kind_check;
alter table public.chat_conversations add constraint chat_conversations_kind_check
  check (kind in ('class_announcements', 'class_parents', 'direct', 'office'));

alter table public.chat_conversations drop constraint if exists chat_conversations_shape;
alter table public.chat_conversations add constraint chat_conversations_shape check (
  (kind = 'direct' and class_id is null and direct_kind is not null and direct_key is not null)
  or (kind = 'office' and class_id is null and direct_kind is null and direct_key like 'office:%')
  or (kind in ('class_announcements', 'class_parents') and class_id is not null and direct_kind is null and direct_key is null)
);

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Roles
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.chat_role(p_user uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p.role::text in ('admin', 'super_admin') then 'admin'
    when p.role::text = 'teacher' then 'teacher'
    when p.role::text = 'front_desk' then 'office'
    when exists (select 1 from public.guardian_user_links g where g.user_id = p_user) then 'parent'
    else 'none'
  end
  from public.profiles p
  where p.id = p_user;
$$;

-- Front desk and admins: the people who read and answer the school office's messages.
create or replace function public.chat_is_office(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.chat_role(p_user) in ('admin', 'office'), false);
$$;

revoke all on function public.chat_is_office(uuid) from public, anon;
grant execute on function public.chat_is_office(uuid) to authenticated;

create or replace function public.chat_identity(p_user uuid, p_class uuid default null)
returns table (display_name text, label text)
language sql
stable
security definer
set search_path = public
as $$
  with r as (select public.chat_role(p_user) as role)
  select
    case
      when r.role = 'parent' then (
        select g.full_name from public.guardian_user_links gul join public.guardians g on g.id = gul.guardian_id
        where gul.user_id = p_user
      )
      else (select coalesce(p.full_name, 'Staff') from public.profiles p where p.id = p_user)
    end,
    case
      when r.role = 'admin' then 'School admin'
      when r.role = 'teacher' then 'Teacher'
      when r.role = 'office' then 'School office'
      when r.role = 'parent' then coalesce(
        'Parent of ' || (
          select string_agg(distinct s.first_name, ', ')
          from public.guardian_user_links gul
          join public.student_guardians sg on sg.guardian_id = gul.guardian_id
          join public.students s on s.id = sg.student_id
          where gul.user_id = p_user
            and s.status in ('enrolled', 'active')
            and (p_class is null or s.class_id = p_class)
        ),
        'Parent'
      )
      else 'Member'
    end
  from r;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Who can read and post
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.chat_can_read(p_conversation uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.chat_conversations%rowtype;
  me uuid := auth.uid();
  my_role text;
begin
  if me is null then return false; end if;
  select * into c from public.chat_conversations where id = p_conversation;
  if not found then return false; end if;
  my_role := coalesce(public.chat_role(me), 'none');

  if c.kind = 'office' then
    return my_role in ('admin', 'office')
      or exists (select 1 from public.chat_members where conversation_id = c.id and user_id = me);
  end if;

  if c.kind = 'direct' then
    if exists (select 1 from public.chat_members where conversation_id = c.id and user_id = me) then
      return true;
    end if;
    -- Teacher-parent messages are a school record; parent-parent messages stay private.
    return my_role = 'admin' and c.direct_kind = 'teacher_parent';
  end if;

  if my_role = 'admin' then return true; end if;
  if my_role = 'teacher' then return c.class_id in (select public.chat_teacher_class_ids(me)); end if;
  if my_role = 'parent' then return c.class_id in (select public.chat_parent_class_ids(me)); end if;
  return false;
end;
$$;

create or replace function public.chat_can_post(p_conversation uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.chat_conversations%rowtype;
  me uuid := auth.uid();
  my_role text;
  other uuid;
begin
  if me is null then return false; end if;
  select * into c from public.chat_conversations where id = p_conversation;
  if not found then return false; end if;
  my_role := coalesce(public.chat_role(me), 'none');

  if c.kind = 'office' then
    if my_role in ('admin', 'office') then return true; end if;
    -- The parent who owns it, while they are still a parent at the school.
    return my_role = 'parent' and exists (select 1 from public.chat_members where conversation_id = c.id and user_id = me);
  end if;

  if c.kind = 'class_announcements' then
    return my_role = 'admin' or (my_role = 'teacher' and c.class_id in (select public.chat_teacher_class_ids(me)));
  end if;

  if c.kind = 'class_parents' then
    if my_role = 'admin' then return true; end if;
    if my_role = 'teacher' then return c.class_id in (select public.chat_teacher_class_ids(me)); end if;
    return my_role = 'parent'
      and c.class_id in (select public.chat_parent_class_ids(me))
      and not exists (select 1 from public.chat_mutes m where m.class_id = c.class_id and m.user_id = me and m.muted_until > now());
  end if;

  -- Direct: still a member, and the relationship still holds (e.g. the teacher still teaches the child's class).
  if not exists (select 1 from public.chat_members where conversation_id = c.id and user_id = me) then return false; end if;
  select user_id into other from public.chat_members where conversation_id = c.id and user_id <> me limit 1;
  return coalesce(other is not null and public.chat_dm_kind(other) = c.direct_kind, false);
end;
$$;

-- Staff replying in an office conversation are labelled "School office", whatever their own role.
create or replace function public.chat_messages_before_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  conv public.chat_conversations%rowtype;
  who record;
begin
  new.sender_id := auth.uid();
  new.created_at := now();
  new.removed_at := null;
  new.removal_kind := null;
  new.body := btrim(new.body);
  if not coalesce(public.chat_can_post(new.conversation_id), false) then
    raise exception 'You can''t post in this conversation';
  end if;
  -- Simple flood protection.
  if (select count(*) from public.chat_messages where sender_id = new.sender_id and created_at > now() - interval '1 minute') >= 20 then
    raise exception 'You are sending messages too quickly. Please wait a moment.';
  end if;
  select * into conv from public.chat_conversations where id = new.conversation_id;
  select * into who from public.chat_identity(new.sender_id, conv.class_id);
  new.sender_name := who.display_name;
  new.sender_label := case
    when conv.kind = 'office' and not exists (
      select 1 from public.chat_members m where m.conversation_id = conv.id and m.user_id = new.sender_id
    ) then 'School office'
    else who.label
  end;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Starting it (parents only)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.chat_start_office()
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid := auth.uid();
  key text;
  conv uuid;
begin
  if me is null or coalesce(public.chat_role(me), 'none') <> 'parent' then
    raise exception 'Only parents can message the school office from here.';
  end if;
  key := 'office:' || me::text;
  select id into conv from public.chat_conversations where direct_key = key;
  if conv is null then
    insert into public.chat_conversations (kind, direct_key, created_by)
    values ('office', key, me)
    on conflict (direct_key) do nothing
    returning id into conv;
    if conv is null then
      select id into conv from public.chat_conversations where direct_key = key;
    else
      insert into public.chat_members (conversation_id, user_id) values (conv, me) on conflict do nothing;
    end if;
  end if;
  return conv;
end;
$$;

revoke all on function public.chat_start_office() from public, anon;
grant execute on function public.chat_start_office() to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Inbox
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.chat_inbox()
returns table (
  conversation_id uuid,
  kind text,
  direct_kind text,
  class_id uuid,
  class_name text,
  title text,
  subtitle text,
  other_user_id uuid,
  last_message_at timestamptz,
  last_preview text,
  last_sender text,
  unread int,
  can_post boolean
)
language sql
stable
security definer
set search_path = public
as $$
  with me as (select auth.uid() as id, public.chat_role(auth.uid()) as role),
  convs as (
    select c.*
    from public.chat_conversations c, me
    where (
        c.kind in ('direct', 'office') and exists (select 1 from public.chat_members m where m.conversation_id = c.id and m.user_id = me.id)
      )
      or (
        -- The office's shared inbox: every parent's office conversation that has a message.
        c.kind = 'office' and me.role in ('admin', 'office') and c.last_message_at is not null
      )
      or (
        c.kind in ('class_announcements', 'class_parents') and (
          (me.role = 'teacher' and c.class_id in (select public.chat_teacher_class_ids(me.id)))
          or (me.role = 'parent' and c.class_id in (select public.chat_parent_class_ids(me.id)))
          or (me.role = 'admin' and c.last_message_at is not null)
        )
      )
  )
  select
    c.id,
    c.kind,
    c.direct_kind,
    c.class_id,
    cl.name,
    case
      when c.kind = 'class_announcements' then cl.name || ' · Announcements'
      when c.kind = 'class_parents' then cl.name || ' · Parents'
      when c.kind = 'office' and o.user_id is null then 'School office'
      else (select i.display_name from public.chat_identity(o.user_id) i)
    end,
    case
      when c.kind = 'class_announcements' then 'From the teachers'
      when c.kind = 'class_parents' then 'Class parents'' chat'
      when c.kind = 'office' and o.user_id is null then 'Front desk and school admins'
      else (select i.label from public.chat_identity(o.user_id) i)
    end,
    o.user_id,
    c.last_message_at,
    lm.preview,
    lm.sender_name,
    (
      select count(*)::int from public.chat_messages x
      where x.conversation_id = c.id
        and x.sender_id is distinct from (select id from me)
        and x.created_at > coalesce((select r.last_read_at from public.chat_reads r where r.conversation_id = c.id and r.user_id = (select id from me)), '-infinity')
        and (
          -- Office staff: only the parent's messages that no one in the office has answered yet.
          c.kind <> 'office' or o.user_id is null or (
            x.sender_id = o.user_id
            and x.created_at > coalesce((
              select max(y.created_at) from public.chat_messages y
              where y.conversation_id = c.id and y.sender_id is distinct from o.user_id
            ), '-infinity')
          )
        )
    ),
    coalesce(public.chat_can_post(c.id), false)
  from convs c
  left join public.classes cl on cl.id = c.class_id
  left join lateral (
    select m.user_id from public.chat_members m where m.conversation_id = c.id and m.user_id <> (select id from me) limit 1
  ) o on true
  left join lateral (
    select case when x.removed_at is null then left(x.body, 120) else 'Message removed' end as preview, x.sender_name
    from public.chat_messages x where x.conversation_id = c.id order by x.created_at desc limit 1
  ) lm on true
  order by c.last_message_at desc nulls last, c.kind;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Email: the parent hears when the office replies (office staff see the Messages badge instead).
--    Also fixes message emails for everyone (see the comment on the role below).
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.email_from_chat_message()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  c public.chat_conversations%rowtype;
  r record;
  staff_roles constant text[] := array['super_admin', 'admin', 'teacher', 'front_desk', 'nurse'];
  who text := coalesce(nullif(btrim(new.sender_name), ''), 'Someone at school');
begin
  if new.removed_at is not null then
    return new;
  end if;
  select * into c from public.chat_conversations where id = new.conversation_id;
  if c.id is null or c.kind = 'class_parents' then
    return new;
  end if;
  if c.kind = 'office' then
    who := 'The school office';
  end if;

  for r in
    -- role as text: profiles.role is an enum, and comparing it with staff_roles (text[]) raised an error that the
    -- handler below swallowed, so no message email was ever queued before this fix.
    select distinct x.user_id, p.role::text as role
    from (
      select m.user_id from public.chat_members m where c.kind in ('direct', 'office') and m.conversation_id = c.id
      union
      select gul.user_id
      from public.students s
      join public.student_guardians sg on sg.student_id = s.id
      join public.guardian_user_links gul on gul.guardian_id = sg.guardian_id
      where c.kind = 'class_announcements' and s.class_id = c.class_id and s.status in ('enrolled', 'active')
    ) x
    left join public.profiles p on p.id = x.user_id
    where x.user_id is distinct from new.sender_id
  loop
    if exists (
      select 1 from public.email_outbox o
      where o.user_id = r.user_id and o.conversation_id = c.id and o.category = 'message' and o.created_at > now() - interval '2 hours'
    ) then
      continue;
    end if;
    perform public.email_enqueue(
      r.user_id,
      'message',
      case when c.kind in ('direct', 'office') then who || ' sent you a message' else 'New class announcement from ' || who end,
      case when c.kind in ('direct', 'office') then who || ' sent you a message' else who || ' posted in the class announcements' end,
      'Open it on the school portal to read it and reply.',
      case when r.role = any(staff_roles) then '/admin/messages/' else '/portal/messages/' end || c.id::text,
      new.id,
      1,
      c.id,
      new.created_at
    );
  end loop;
  return new;
exception when others then
  raise warning 'email_from_chat_message failed: %', sqlerrm;
  return new;
end;
$$;


-- View row checks on the result, welfare and exam summary views (see docs/migrations/20261123_view_row_checks.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- View row checks: result, welfare and exam summaries (see docs/migrations/20261123_view_row_checks.sql)
-- ---------------------------------------------------------------------------------------------------------------

-- 1. Result and welfare summaries: run as the reader, so the tables' row rules apply.
alter view public.academic_student_subject_term_summary set (security_invoker = true);
alter view public.academic_student_term_summary set (security_invoker = true);
alter view public.welfare_student_term_summary set (security_invoker = true);

-- 2. Exam views: staff, or a conductor assigned to the session.
create or replace function public.can_see_exam_session(p_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_staff(), false)
      or exists (
        select 1
        from public.exam_conductor_user_links l
        join public.exam_session_conductors sc on sc.conductor_id = l.conductor_id
        where l.user_id = auth.uid()
          and sc.session_id = p_session
      );
$$;
revoke all on function public.can_see_exam_session(uuid) from public, anon;
grant execute on function public.can_see_exam_session(uuid) to authenticated;

create or replace view public.exam_attempt_list_v as
select
  a.id as attempt_id,
  a.session_id,
  a.student_id,
  st.admission_number,
  st.first_name,
  st.last_name,
  a.obtained_marks,
  a.max_marks,
  a.percent,
  a.status,
  a.locked_at,
  a.lock_count,
  a.started_at,
  a.submitted_at
from public.exam_attempts a
join public.students st on st.id = a.student_id
where public.can_see_exam_session(a.session_id);

create or replace view public.exam_session_summary_v as
select
  s.id as session_id,
  s.test_id,
  t.name as test_name,
  t.subject_id,
  sub.name as subject_name,
  s.class_id,
  c.level as class_level,
  c.name as class_name,
  s.starts_at,
  s.ends_at,
  s.status,
  count(a.id) filter (where a.submitted_at is not null) as completions,
  count(a.id) filter (where a.submitted_at is null) as pending,
  count(a.id) filter (where a.locked_at is not null) as locked,
  coalesce(avg(a.percent), 0) as average_percent,
  coalesce(max(a.percent), 0) as highest_percent,
  coalesce(min(a.percent), 0) as lowest_percent
from public.exam_test_sessions s
join public.exam_tests t on t.id = s.test_id
left join public.subjects sub on sub.id = t.subject_id
left join public.classes c on c.id = s.class_id
left join public.exam_attempts a on a.session_id = s.id
where public.can_see_exam_session(s.id)
group by s.id, s.test_id, t.name, t.subject_id, sub.name, s.class_id, c.level, c.name, s.starts_at, s.ends_at, s.status;

-- 3. Nobody signed out reads any of them.
revoke all on public.academic_student_subject_term_summary from anon, authenticated;
revoke all on public.academic_student_term_summary from anon, authenticated;
revoke all on public.welfare_student_term_summary from anon, authenticated;
revoke all on public.exam_attempt_list_v from anon, authenticated;
revoke all on public.exam_session_summary_v from anon, authenticated;
grant select on public.academic_student_subject_term_summary to authenticated;
grant select on public.academic_student_term_summary to authenticated;
grant select on public.welfare_student_term_summary to authenticated;
grant select on public.exam_attempt_list_v to authenticated;
grant select on public.exam_session_summary_v to authenticated;


-- Exam conductor access: own link rows and checked unlocks (see docs/migrations/20261123b_exam_conductor_access.sql)

-- ---------------------------------------------------------------------------------------------------------------
-- Exam conductor access: own link rows, checked unlocks (see docs/migrations/20261123b_exam_conductor_access.sql)
-- ---------------------------------------------------------------------------------------------------------------

-- 1. Conductor checks that see the link rows, with definite answers.
create or replace function public.is_exam_conductor()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(exists (select 1 from public.exam_conductor_user_links l where l.user_id = auth.uid()), false);
$$;
revoke all on function public.is_exam_conductor() from public, anon;
grant execute on function public.is_exam_conductor() to authenticated;

create or replace function public.can_conduct_session(session_uuid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(exists (
    select 1
    from public.exam_conductor_user_links l
    join public.exam_session_conductors sc on sc.conductor_id = l.conductor_id
    where l.user_id = auth.uid()
      and sc.session_id = session_uuid
  ), false);
$$;
revoke all on function public.can_conduct_session(uuid) from public, anon;
grant execute on function public.can_conduct_session(uuid) to authenticated;

-- 2. A conductor reads their own link and their own assignments.
drop policy if exists exam_conductor_user_links_own_select on public.exam_conductor_user_links;
create policy exam_conductor_user_links_own_select
  on public.exam_conductor_user_links
  for select
  to authenticated
  using (user_id = auth.uid());

drop policy if exists exam_session_conductors_own_select on public.exam_session_conductors;
create policy exam_session_conductors_own_select
  on public.exam_session_conductors
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.exam_conductor_user_links l
      where l.user_id = auth.uid()
        and l.conductor_id = exam_session_conductors.conductor_id
    )
  );

-- 3. Unlocking through one checked function; no direct updates by conductors.
drop policy if exists exam_attempts_conductor_unlock on public.exam_attempts;

-- Unlock one attempt (p_attempt) or every locked attempt in the session (p_attempt null; a note is required).
-- Returns how many attempts were unlocked.
create or replace function public.exam_unlock_attempts(p_session uuid, p_attempt uuid default null, p_note text default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_ids uuid[];
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if p_attempt is null and v_note is null then
    raise exception 'Enter a reason for unlocking everyone.';
  end if;

  with done as (
    update public.exam_attempts a
    set locked_at = null,
        locked_reason = null,
        status = case when a.status = 'locked' and a.submitted_at is null then 'in_progress' else a.status end,
        unlocked_at = now(),
        unlocked_by = auth.uid(),
        unlock_note = v_note
    where a.session_id = p_session
      and a.locked_at is not null
      and (p_attempt is null or a.id = p_attempt)
    returning a.id
  )
  select coalesce(array_agg(id), '{}') into v_ids from done;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, case when p_attempt is null then 'bulk_unlock' else 'unlock' end,
         jsonb_build_object('unlock_note', v_note, 'unlocked_by', auth.uid())
  from unnest(v_ids) as x;

  return coalesce(array_length(v_ids, 1), 0);
end;
$$;
revoke all on function public.exam_unlock_attempts(uuid, uuid, text) from public, anon;
grant execute on function public.exam_unlock_attempts(uuid, uuid, text) to authenticated;

-- 4. Conductors read the malpractice records of their sessions; only the functions above write them.
drop policy if exists exam_malpractice_conductor_all on public.exam_malpractice_events;
drop policy if exists exam_malpractice_conductor_select on public.exam_malpractice_events;
create policy exam_malpractice_conductor_select
  on public.exam_malpractice_events
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.exam_attempts a
      where a.id = exam_malpractice_events.attempt_id
        and public.can_conduct_session(a.session_id)
    )
  );


-- ===== From migrations/20261124_exam_lockouts_and_time.sql =====
-- Exam lock-outs and time limits (24 Nov 2026). Run after 20261123b_exam_conductor_access.sql. Safe to run twice.
--
-- Decisions (the user):
--   * Leaving the exam page is always recorded, but the exam only locks if the pupil is away for 10 seconds or more.
--     Before, any loss of focus (a phone screen dimming, a pop-up) locked it at once.
--   * The test's time limit is enforced per pupil. The clock runs only while the pupil is on the exam page: it stops
--     while they are away, locked, or cut off (power cut, lost connection), so an interruption costs no time.
--     Answers are handed in automatically when time runs out. Conductors and staff can add time.
--   * Unlocking takes a reason from a fixed list (power cut, network, device problem, left the page, other).
--
-- How the clock works (exam_attempts):
--   used_seconds      time already used in finished stretches
--   clock_started_at  start of the current stretch (null = clock stopped)
--   last_seen_at      last check-in from the pupil's page (every 15 seconds while open)
--   away_since        when the page was hidden or lost focus
--   extra_seconds     time added by a conductor or staff
-- Time left = duration + extra - used - (now - clock_started_at while running).
-- A check-in more than 45 seconds after the last one means the page was cut off (power, network, closed): the clock
-- is stopped at the last check-in and the exam is locked with the reason "interrupted", so a conductor lets the
-- pupil back in. Away 10+ seconds locks with "left_page".
--
-- All pupil calls go through exam_checkin(); pupils still can't update attempts directly.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------------------------------------------------

alter table public.exam_attempts
  add column if not exists used_seconds int not null default 0 check (used_seconds >= 0),
  add column if not exists clock_started_at timestamptz,
  add column if not exists last_seen_at timestamptz,
  add column if not exists away_since timestamptz,
  add column if not exists extra_seconds int not null default 0 check (extra_seconds between 0 and 7200),
  add column if not exists unlock_reason text check (unlock_reason is null or unlock_reason in (
    'power_cut', 'network', 'device', 'left_page', 'other'
  ));

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Helpers
-- ---------------------------------------------------------------------------------------------------------------

-- Seconds left on an attempt (can be negative). Null when the test has no time limit.
create or replace function public.exam_seconds_left(p_attempt uuid)
returns int
language sql
stable
security definer
set search_path = public
as $$
  select case when t.duration_minutes is null or t.duration_minutes <= 0 then null else
    t.duration_minutes * 60 + a.extra_seconds - a.used_seconds
      - case when a.clock_started_at is not null then floor(extract(epoch from (now() - a.clock_started_at)))::int else 0 end
  end
  from public.exam_attempts a
  join public.exam_test_sessions s on s.id = a.session_id
  join public.exam_tests t on t.id = s.test_id
  where a.id = p_attempt;
$$;

revoke all on function public.exam_seconds_left(uuid) from public, anon, authenticated;

-- Stop the clock (adds the running stretch to used_seconds), up to p_until (default now).
create or replace function public.exam_stop_clock(p_attempt uuid, p_until timestamptz default null)
returns void
language sql
security definer
set search_path = public
as $$
  update public.exam_attempts
  set used_seconds = used_seconds + greatest(0, floor(extract(epoch from (coalesce(p_until, now()) - clock_started_at)))::int),
      clock_started_at = null
  where id = p_attempt and clock_started_at is not null;
$$;

revoke all on function public.exam_stop_clock(uuid, timestamptz) from public, anon, authenticated;

create or replace function public.exam_lock_internal(p_attempt uuid, p_reason text, p_data jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.exam_stop_clock(p_attempt);
  update public.exam_attempts
  set locked_at = now(),
      locked_reason = p_reason,
      lock_count = lock_count + 1,
      status = 'locked',
      away_since = null
  where id = p_attempt and locked_at is null and submitted_at is null;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (p_attempt, 'lock', jsonb_build_object('reason', p_reason) || coalesce(p_data, '{}'::jsonb));
end;
$$;

revoke all on function public.exam_lock_internal(uuid, text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. The pupil's page checks in: on load, every 15 seconds, when it is hidden or loses focus ('away') and when it
--    comes back ('back', with how long the browser says it was hidden).
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.exam_checkin(p_attempt uuid, p_event text, p_hidden_seconds int default null)
returns table (status text, seconds_left int, locked boolean, submitted boolean, locked_reason text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_away int;
  v_left int;
begin
  if v_student is null then
    raise exception 'Not a learner user';
  end if;
  if p_event is null or p_event not in ('load', 'heartbeat', 'away', 'back') then
    raise exception 'Unknown check-in';
  end if;
  select * into a from public.exam_attempts x where x.id = p_attempt and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;

  if a.submitted_at is null and a.locked_at is null and public.can_student_access_session(a.session_id) then
    if p_event = 'away' then
      perform public.exam_stop_clock(a.id);
      update public.exam_attempts x set away_since = coalesce(x.away_since, now()), last_seen_at = now() where x.id = a.id;
      insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
      values (a.id, 'left_page', '{}'::jsonb);

    elsif a.clock_started_at is not null and a.last_seen_at is not null and now() - a.last_seen_at > interval '45 seconds' then
      -- The page was cut off (power, network, browser closed). Count time only up to the last check-in.
      perform public.exam_stop_clock(a.id, a.last_seen_at);
      perform public.exam_lock_internal(a.id, 'interrupted',
        jsonb_build_object('seconds_away', floor(extract(epoch from (now() - a.last_seen_at)))::int));

    else
      v_away := greatest(
        coalesce(floor(extract(epoch from (now() - a.away_since)))::int, 0),
        case when p_event = 'back' then least(greatest(coalesce(p_hidden_seconds, 0), 0), 86400) else 0 end
      );
      if v_away >= 10 then
        perform public.exam_lock_internal(a.id, 'left_page', jsonb_build_object('seconds_away', v_away));
      else
        if a.away_since is not null then
          insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
          values (a.id, 'back', jsonb_build_object('seconds_away', v_away));
        end if;
        update public.exam_attempts x
        set away_since = null,
            clock_started_at = coalesce(x.clock_started_at, now()),
            last_seen_at = now(),
            status = case when x.status = 'locked' then 'in_progress' else x.status end
        where x.id = a.id;

        v_left := public.exam_seconds_left(a.id);
        if v_left is not null and v_left <= 0 then
          perform public.exam_stop_clock(a.id);
          insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
          values (a.id, 'time_up', '{}'::jsonb);
          perform public.submit_exam_attempt(a.id);
        end if;
      end if;
    end if;
  end if;

  select * into a from public.exam_attempts x where x.id = p_attempt;
  status := a.status;
  seconds_left := greatest(public.exam_seconds_left(a.id), 0);
  locked := a.locked_at is not null;
  submitted := a.submitted_at is not null;
  locked_reason := a.locked_reason;
  return next;
end;
$$;

revoke all on function public.exam_checkin(uuid, text, int) from public, anon;
grant execute on function public.exam_checkin(uuid, text, int) to authenticated;

-- Older pages (still open during the deploy) call lock_exam_attempt on any loss of focus. Treat it as 'away' so
-- the 10-second rule applies to them too.
create or replace function public.lock_exam_attempt(attempt_uuid uuid, reason text, event_data jsonb default '{}'::jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.exam_checkin(attempt_uuid, 'away', null);
end;
$$;

-- Starting the exam starts the clock.
create or replace function public.exam_attempts_start_clock()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.clock_started_at := coalesce(new.clock_started_at, now());
  new.last_seen_at := coalesce(new.last_seen_at, now());
  return new;
end;
$$;

drop trigger if exists exam_attempts_start_clock on public.exam_attempts;
create trigger exam_attempts_start_clock
  before insert on public.exam_attempts
  for each row execute function public.exam_attempts_start_clock();

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Answers can't be saved once time is up (a minute's grace for a slow connection)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.exam_answers_time_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_left int;
begin
  -- Only pupils' saves; staff marking is not limited.
  if public.current_student_id() is null then
    return new;
  end if;
  v_left := public.exam_seconds_left(new.attempt_id);
  if v_left is not null and v_left < -60 then
    raise exception 'Time is up for this exam.';
  end if;
  return new;
end;
$$;

drop trigger if exists exam_answers_time_guard on public.exam_attempt_answers;
create trigger exam_answers_time_guard
  before insert or update on public.exam_attempt_answers
  for each row execute function public.exam_answers_time_guard();

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Unlocking (reason from a list) and adding time
-- ---------------------------------------------------------------------------------------------------------------

drop function if exists public.exam_unlock_attempts(uuid, uuid, text);
create or replace function public.exam_unlock_attempts(
  p_session uuid,
  p_attempt uuid default null,
  p_note text default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_ids uuid[];
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if p_reason is not null and p_reason not in ('power_cut', 'network', 'device', 'left_page', 'other') then
    raise exception 'Choose why the exam is being unlocked.';
  end if;
  if p_reason = 'other' and v_note is null then
    raise exception 'Say why the exam is being unlocked.';
  end if;
  if p_reason is null and v_note is null then
    raise exception 'Choose why the exam is being unlocked.';
  end if;

  -- The clock starts again when the pupil's page next checks in.
  with done as (
    update public.exam_attempts a
    set locked_at = null,
        locked_reason = null,
        status = case when a.status = 'locked' and a.submitted_at is null then 'in_progress' else a.status end,
        clock_started_at = null,
        away_since = null,
        last_seen_at = null,
        unlocked_at = now(),
        unlocked_by = auth.uid(),
        unlock_note = v_note,
        unlock_reason = p_reason
    where a.session_id = p_session
      and a.locked_at is not null
      and (p_attempt is null or a.id = p_attempt)
    returning a.id
  )
  select coalesce(array_agg(id), '{}') into v_ids from done;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, case when p_attempt is null then 'bulk_unlock' else 'unlock' end,
         jsonb_build_object('unlock_reason', p_reason, 'unlock_note', v_note, 'unlocked_by', auth.uid())
  from unnest(v_ids) as x;

  return coalesce(array_length(v_ids, 1), 0);
end;
$$;

revoke all on function public.exam_unlock_attempts(uuid, uuid, text, text) from public, anon;
grant execute on function public.exam_unlock_attempts(uuid, uuid, text, text) to authenticated;

-- Add minutes for the ticked pupils (p_attempts) or, when p_attempts is null, everyone in the session who hasn't
-- handed in. A reason is required: late_start, interruption, access_arrangement (e.g. extra time agreed for a
-- pupil's needs) or other (with a note). Returns how many pupils got the time.
drop function if exists public.exam_add_time(uuid, uuid, int, text);
create or replace function public.exam_add_time(p_session uuid, p_attempts uuid[], p_minutes int, p_reason text, p_note text default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ids uuid[];
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if p_minutes is null or p_minutes not between 1 and 60 then
    raise exception 'Add between 1 and 60 minutes.';
  end if;
  if p_reason is null or p_reason not in ('late_start', 'interruption', 'access_arrangement', 'other') then
    raise exception 'Choose why the time is being added.';
  end if;
  if p_reason = 'other' and v_note is null then
    raise exception 'Say why the time is being added.';
  end if;
  if p_attempts is not null and cardinality(p_attempts) = 0 then
    raise exception 'Tick the learners to give time to, or choose everyone.';
  end if;

  with done as (
    update public.exam_attempts a
    set extra_seconds = least(7200, a.extra_seconds + p_minutes * 60)
    where a.session_id = p_session
      and a.submitted_at is null
      and (p_attempts is null or a.id = any(p_attempts))
    returning a.id
  )
  select coalesce(array_agg(id), '{}') into v_ids from done;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, 'extra_time', jsonb_build_object('minutes', p_minutes, 'reason', p_reason, 'note', v_note,
                                             'everyone', p_attempts is null, 'added_by', auth.uid())
  from unnest(v_ids) as x;

  return coalesce(array_length(v_ids, 1), 0);
end;
$$;

revoke all on function public.exam_add_time(uuid, uuid[], int, text, text) from public, anon;
grant execute on function public.exam_add_time(uuid, uuid[], int, text, text) to authenticated;

-- The test's name and time limit for the exam room page (conductors who aren't staff can't read exam_tests).
create or replace function public.exam_room_info(p_session uuid)
returns table (test_name text, duration_minutes int)
language sql
stable
security definer
set search_path = public
as $$
  select t.name, t.duration_minutes
  from public.exam_test_sessions s
  join public.exam_tests t on t.id = s.test_id
  where s.id = p_session
    and (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false));
$$;

revoke all on function public.exam_room_info(uuid) from public, anon;
grant execute on function public.exam_room_info(uuid) to authenticated;


-- ===== From migrations/20261124b_exam_hand_in_access_approval.sql =====
-- Exams: hand-in when a session closes, who can set tests, and approving questions (24 Nov 2026).
-- Run after 20261124_exam_lockouts_and_time.sql. Safe to run twice. 20261124c_exam_close_schedule.sql (needs
-- pg_cron) then hands in open attempts automatically every 15 minutes.
--
-- Decisions (the user, 24 Nov 2026):
--   * Admins approve exam questions (the policy's "examination board").
--   * Tests and questions: admins, and teachers of the subject. Front desk and the nurse lose access to questions.
--   * A teacher schedules a test only for classes they teach that subject in. Admins schedule any class.
--
-- 1. Hand-in. A pupil still writing when the session closes (or who closed the browser and never came back) used to
--    keep an open attempt for ever: handing in was refused once the session had ended, so it was never marked.
--    exam_hand_in_open() hands in every open attempt of a session with the answers already saved (staff or the
--    session's conductor, e.g. at the end of the exam in the hall); exam_close_ended_sessions() does it for every
--    session whose end has passed (scheduled).
-- 2. Access: can_manage_test() and the test/question/solution/session rules no longer let every non-teaching staff
--    member in. Staff can still read sessions (to run exam rooms); questions are for admins and the subject's
--    teachers, and for pupils only while their session is open (unchanged).
-- 3. Approval: exam_tests.approval_status draft → submitted → approved, or returned with comments. A session can
--    only be opened (status active) for an approved test. Changing an approved or submitted test's questions, time
--    or subject puts it back to draft; while a session for it is open, those changes are refused. Tests that already
--    have a session count as approved. Each test belongs to a term; questions are due on Friday of week 2.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Handing in open attempts
-- ---------------------------------------------------------------------------------------------------------------

-- Marks an attempt with the answers saved so far and hands it in. Internal (no permission check).
create or replace function public.exam_finalise_attempt(p_attempt uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_test uuid;
  v_has_manual boolean;
  v_max numeric(10,2);
  v_obt numeric(10,2);
begin
  select s.test_id into v_test
  from public.exam_attempts a join public.exam_test_sessions s on s.id = a.session_id
  where a.id = p_attempt and a.submitted_at is null;
  if v_test is null then
    return;
  end if;

  perform public.exam_stop_clock(p_attempt);
  update public.exam_attempts
  set submitted_at = now(), status = 'submitted', locked_at = null, away_since = null
  where id = p_attempt;

  with qs as (
    select id, question_type, marks from public.exam_questions where test_id = v_test and active = true
  ), scored as (
    select qs.id as question_id, qs.marks,
      case
        when qs.question_type in ('mcq_single', 'true_false') then
          (coalesce(ans.answer->>'value', '') = coalesce(sol.correct_answer->>'value', ''))
        when qs.question_type = 'fill_blank' then
          lower(btrim(coalesce(ans.answer->>'value', ''))) = lower(btrim(coalesce(sol.correct_answer->>'value', '')))
        else null
      end as is_correct
    from qs
    left join public.exam_question_solutions sol on sol.question_id = qs.id
    left join public.exam_attempt_answers ans on ans.question_id = qs.id and ans.attempt_id = p_attempt
  )
  update public.exam_attempt_answers a
  set is_correct = s.is_correct,
      awarded_marks = case when s.is_correct then s.marks else 0 end,
      marked_at = now()
  from scored s
  where a.attempt_id = p_attempt and a.question_id = s.question_id and s.is_correct is not null;

  select coalesce(sum(q.marks), 0),
         coalesce(sum(case when a.is_correct = true then q.marks else 0 end), 0),
         bool_or(q.question_type in ('short_answer', 'essay', 'mcq_multi'))
  into v_max, v_obt, v_has_manual
  from public.exam_questions q
  left join public.exam_attempt_answers a on a.question_id = q.id and a.attempt_id = p_attempt
  where q.test_id = v_test and q.active = true;

  update public.exam_attempts
  set max_marks = v_max,
      obtained_marks = v_obt,
      percent = case when v_max > 0 then (v_obt / v_max) * 100 else 0 end,
      graded_at = case when coalesce(v_has_manual, false) = false then now() else graded_at end,
      status = case when coalesce(v_has_manual, false) = false then 'graded' else 'submitted' end
  where id = p_attempt;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (p_attempt, 'handed_in_by_school', jsonb_build_object('reason', p_reason, 'by', auth.uid()));
end;
$$;

revoke all on function public.exam_finalise_attempt(uuid, text) from public, anon, authenticated;

-- "Hand in everyone still writing" for one session. Staff or the session's conductor. Returns how many.
create or replace function public.exam_hand_in_open(p_session uuid, p_note text default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n int := 0;
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  for r in select id from public.exam_attempts where session_id = p_session and submitted_at is null loop
    perform public.exam_finalise_attempt(r.id, coalesce(nullif(btrim(coalesce(p_note, '')), ''), 'end_of_exam'));
    n := n + 1;
  end loop;
  return n;
end;
$$;

revoke all on function public.exam_hand_in_open(uuid, text) from public, anon;
grant execute on function public.exam_hand_in_open(uuid, text) to authenticated;

-- Every session whose end passed more than 2 hours ago: hand in what is still open. For the scheduled job.
-- The grace period gives staff time to notice an end date set too early and move it before anyone is handed in;
-- a school hand-in can also be undone (exam_reopen_attempt), so it is never final the way a pupil's own Submit is.
create or replace function public.exam_close_ended_sessions()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  r record;
  n int := 0;
begin
  for r in
    select a.id
    from public.exam_attempts a
    join public.exam_test_sessions s on s.id = a.session_id
    where a.submitted_at is null and s.ends_at is not null and s.ends_at < now() - interval '2 hours'
      and (a.last_seen_at is null or a.last_seen_at < now() - interval '30 minutes')
  loop
    perform public.exam_finalise_attempt(r.id, 'session_closed');
    n := n + 1;
  end loop;
  return n;
end;
$$;

revoke all on function public.exam_close_ended_sessions() from public, anon, authenticated;

-- Let a pupil back in after the school handed them in (automatically or with "Hand in everyone"). Staff or the
-- session's conductor, with a reason. Not for a pupil who pressed Submit themselves, nor once results are released.
-- The session must still be open to pupils (move its end date first if needed). Their clock carries on.
create or replace function public.exam_reopen_attempt(p_attempt uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  s public.exam_test_sessions%rowtype;
  v_by_school boolean;
begin
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That learner''s exam was not found.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(a.session_id), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Say why the learner is being let back in.';
  end if;
  if a.submitted_at is null then
    raise exception 'This learner hasn''t been handed in.';
  end if;
  select (e.event_type = 'handed_in_by_school') into v_by_school
  from public.exam_malpractice_events e
  where e.attempt_id = a.id and e.event_type in ('handed_in_by_school', 'submit', 'time_up', 'reopened')
  order by e.created_at desc limit 1;
  if not coalesce(v_by_school, false) then
    raise exception 'This learner handed in their own answers (or their time ran out), so it can''t be reopened.';
  end if;
  select * into s from public.exam_test_sessions where id = a.session_id;
  if s.results_released_at is not null then
    raise exception 'Results for this session have been released, so it can''t be reopened.';
  end if;
  if not (s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now()) and (s.starts_at is null or s.starts_at <= now())) then
    raise exception 'The session is closed to learners. Move its end date first, then let the learner back in.';
  end if;

  update public.exam_attempts
  set submitted_at = null, graded_at = null, status = 'in_progress',
      locked_at = null, locked_reason = null, clock_started_at = null, last_seen_at = null, away_since = null
  where id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'reopened', jsonb_build_object('reason', btrim(p_reason), 'by', auth.uid()));
end;
$$;

revoke all on function public.exam_reopen_attempt(uuid, text) from public, anon;
grant execute on function public.exam_reopen_attempt(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Who can set tests and schedule sessions
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.can_manage_test(p_test uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    coalesce(public.is_admin(), false)
    or (
      public.current_role() = 'teacher'
      and exists (
        select 1
        from public.exam_tests t
        where t.id = p_test
          and (t.created_by = auth.uid() or public.teacher_teaches_subject(t.subject_id))
      )
    );
$$;

drop policy if exists exam_tests_staff_all on public.exam_tests;
create policy exam_tests_staff_all
  on public.exam_tests
  for all
  to authenticated
  using (
    coalesce(public.is_admin(), false)
    or (public.current_role() = 'teacher' and (created_by = auth.uid() or public.teacher_teaches_subject(subject_id)))
  )
  with check (
    coalesce(public.is_admin(), false)
    or (public.current_role() = 'teacher' and public.teacher_teaches_subject(subject_id))
  );

drop policy if exists exam_questions_student_select on public.exam_questions;
create policy exam_questions_student_select
  on public.exam_questions
  for select
  to authenticated
  using (
    coalesce(public.can_manage_test(test_id), false)
    or exists(
      select 1
      from public.exam_test_sessions s
      inner join public.student_user_links sul on sul.user_id = auth.uid()
      inner join public.students st on st.id = sul.student_id
      where s.test_id = exam_questions.test_id
        and s.active = true
        and (s.class_id is null or s.class_id = st.class_id)
        and (
          (s.status = 'active' and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now()))
          or s.results_released_at is not null
        )
    )
  );

drop policy if exists exam_question_solutions_student_select on public.exam_question_solutions;
create policy exam_question_solutions_student_select
  on public.exam_question_solutions
  for select
  to authenticated
  using (
    exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and coalesce(public.can_manage_test(q.test_id), false))
    or exists(
      select 1
      from public.exam_questions q
      inner join public.exam_test_sessions s on s.test_id = q.test_id
      inner join public.student_user_links sul on sul.user_id = auth.uid()
      inner join public.students st on st.id = sul.student_id
      where q.id = exam_question_solutions.question_id
        and s.active = true
        and (s.class_id is null or s.class_id = st.class_id)
        and s.results_released_at is not null
    )
  );

-- Sessions: staff read them (exam rooms, published lists); admins and the subject's teachers change them, and a
-- teacher only for a class they teach that subject in.
create or replace function public.can_schedule_test(p_test uuid, p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (
      public.current_role() = 'teacher'
      and p_class is not null
      and coalesce(public.can_manage_test(p_test), false)
      and exists (
        select 1 from public.exam_tests t
        where t.id = p_test and coalesce(public.teacher_teaches(p_class, t.subject_id), false)
      )
    );
$$;

revoke all on function public.can_schedule_test(uuid, uuid) from public, anon;
grant execute on function public.can_schedule_test(uuid, uuid) to authenticated;

drop policy if exists exam_sessions_staff_all on public.exam_test_sessions;
drop policy if exists exam_sessions_staff_select on public.exam_test_sessions;
drop policy if exists exam_sessions_manage on public.exam_test_sessions;
create policy exam_sessions_staff_select
  on public.exam_test_sessions
  for select
  to authenticated
  using (coalesce(public.is_staff(), false));
create policy exam_sessions_manage
  on public.exam_test_sessions
  for all
  to authenticated
  using (coalesce(public.can_schedule_test(test_id, class_id), false))
  with check (coalesce(public.can_schedule_test(test_id, class_id), false));

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Approving questions
-- ---------------------------------------------------------------------------------------------------------------

alter table public.exam_tests
  add column if not exists academic_term_id uuid references public.academic_terms(id) on delete set null,
  add column if not exists approval_status text not null default 'draft'
    check (approval_status in ('draft', 'submitted', 'approved', 'returned')),
  add column if not exists submitted_at timestamptz,
  add column if not exists submitted_by uuid references auth.users(id) on delete set null,
  add column if not exists reviewed_at timestamptz,
  add column if not exists reviewed_by uuid references auth.users(id) on delete set null,
  add column if not exists review_note text check (review_note is null or length(review_note) <= 2000);

-- First run only: tests already used in a session count as approved, and take that session's term.
do $$
begin
  if not exists (select 1 from public.exam_tests where approval_status <> 'draft' or reviewed_at is not null) then
    update public.exam_tests t
    set approval_status = 'approved', reviewed_at = now()
    where exists (select 1 from public.exam_test_sessions s where s.test_id = t.id);
  end if;
end;
$$;
update public.exam_tests t
set academic_term_id = (
  select s.academic_term_id from public.exam_test_sessions s
  where s.test_id = t.id and s.academic_term_id is not null
  order by s.created_at desc limit 1
)
where t.academic_term_id is null;

create index if not exists exam_tests_term_status_idx on public.exam_tests (academic_term_id, approval_status);

create table if not exists public.exam_test_events (
  id uuid primary key default gen_random_uuid(),
  test_id uuid not null references public.exam_tests(id) on delete cascade,
  action text not null check (action in ('submitted', 'approved', 'returned', 'back_to_draft')),
  note text,
  detail jsonb not null default '{}'::jsonb,
  done_at timestamptz not null default now(),
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text
);
create index if not exists exam_test_events_test_idx on public.exam_test_events (test_id, done_at);
alter table public.exam_test_events enable row level security;
drop policy if exists exam_test_events_read on public.exam_test_events;
create policy exam_test_events_read on public.exam_test_events
  for select to authenticated
  using (coalesce(public.can_manage_test(test_id), false));
revoke all on public.exam_test_events from anon;
revoke insert, update, delete, truncate on public.exam_test_events from authenticated;
grant select on public.exam_test_events to authenticated;

create or replace function public.exam_actor_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(p.full_name), ''), p.email, 'Staff') from public.profiles p where p.id = auth.uid();
$$;
revoke all on function public.exam_actor_name() from public, anon, authenticated;

-- Friday of week 2 of a term (week 1 ends on the first Friday on or after the first day).
create or replace function public.exam_questions_due(p_term uuid)
returns date
language sql
stable
security definer
set search_path = public
as $$
  select t.starts_on + ((5 - extract(isodow from t.starts_on)::int + 7) % 7) + 7
  from public.academic_terms t
  where t.id = p_term and t.starts_on is not null;
$$;
revoke all on function public.exam_questions_due(uuid) from public, anon;
grant execute on function public.exam_questions_due(uuid) to authenticated;

-- Only the functions below change approval_status and the review columns.
create or replace function public.exam_tests_approval_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('app.exam_approval', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.approval_status := 'draft';
    new.submitted_at := null; new.submitted_by := null;
    new.reviewed_at := null; new.reviewed_by := null; new.review_note := null;
    return new;
  end if;
  if new.approval_status is distinct from old.approval_status
     or new.submitted_at is distinct from old.submitted_at or new.submitted_by is distinct from old.submitted_by
     or new.reviewed_at is distinct from old.reviewed_at or new.reviewed_by is distinct from old.reviewed_by
     or new.review_note is distinct from old.review_note then
    raise exception 'Use Send for approval, Approve or Send back to change a test''s approval.';
  end if;
  -- Changing the time allowed or the subject of a submitted or approved test needs approval again.
  if old.approval_status in ('submitted', 'approved')
     and (new.duration_minutes is distinct from old.duration_minutes or new.subject_id is distinct from old.subject_id) then
    if exists (
      select 1 from public.exam_test_sessions s
      where s.test_id = old.id and s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now())
    ) then
      raise exception 'This test is open to learners in a session. Set that session to draft first, then change the test.';
    end if;
    new.approval_status := 'draft';
    insert into public.exam_test_events (test_id, action, note, done_by, done_by_name)
    values (old.id, 'back_to_draft', 'Time or subject changed', auth.uid(), public.exam_actor_name());
  end if;
  return new;
end;
$$;

drop trigger if exists exam_tests_approval_guard on public.exam_tests;
create trigger exam_tests_approval_guard
  before insert or update on public.exam_tests
  for each row execute function public.exam_tests_approval_guard();

-- Changing questions of a submitted or approved test puts it back to draft (refused while a session is open).
create or replace function public.exam_questions_approval_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_test uuid;
  v_status text;
begin
  if tg_table_name = 'exam_question_solutions' then
    select q.test_id into v_test from public.exam_questions q where q.id = coalesce(new.question_id, old.question_id);
  else
    v_test := coalesce(new.test_id, old.test_id);
  end if;
  select approval_status into v_status from public.exam_tests where id = v_test;
  if v_status in ('submitted', 'approved') then
    if exists (
      select 1 from public.exam_test_sessions s
      where s.test_id = v_test and s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now())
    ) then
      raise exception 'This test is open to learners in a session. Set that session to draft first, then change the questions.';
    end if;
    perform set_config('app.exam_approval', 'on', true);
    update public.exam_tests set approval_status = 'draft' where id = v_test;
    perform set_config('app.exam_approval', '', true);
    insert into public.exam_test_events (test_id, action, note, done_by, done_by_name)
    values (v_test, 'back_to_draft', 'Questions changed', auth.uid(), public.exam_actor_name());
  end if;
  return coalesce(new, old);
end;
$$;

drop trigger if exists exam_questions_approval_guard on public.exam_questions;
create trigger exam_questions_approval_guard
  before insert or update or delete on public.exam_questions
  for each row execute function public.exam_questions_approval_guard();
drop trigger if exists exam_question_solutions_approval_guard on public.exam_question_solutions;
create trigger exam_question_solutions_approval_guard
  before insert or update or delete on public.exam_question_solutions
  for each row execute function public.exam_questions_approval_guard();

-- A session can only be opened to pupils for an approved test.
create or replace function public.exam_sessions_need_approval()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.active and new.status = 'active'
     and coalesce((select approval_status from public.exam_tests where id = new.test_id), 'draft') <> 'approved' then
    raise exception 'This test hasn''t been approved yet. Save the session as draft; it can open once an admin approves the questions.';
  end if;
  return new;
end;
$$;

drop trigger if exists exam_sessions_need_approval on public.exam_test_sessions;
create trigger exam_sessions_need_approval
  before insert or update of status, active, test_id on public.exam_test_sessions
  for each row execute function public.exam_sessions_need_approval();

-- Teacher (or admin) sends a test for approval.
create or replace function public.exam_submit_test(p_test uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.exam_tests%rowtype;
begin
  if not coalesce(public.can_manage_test(p_test), false) then
    raise exception 'Only the subject''s teachers and admins can send this test for approval.';
  end if;
  select * into t from public.exam_tests where id = p_test for update;
  if t.approval_status not in ('draft', 'returned') then
    raise exception 'This test has already been sent for approval.';
  end if;
  if t.academic_term_id is null then
    raise exception 'Choose the term this test is for, then send it.';
  end if;
  if not exists (select 1 from public.exam_questions q where q.test_id = p_test and q.active) then
    raise exception 'Add the questions first.';
  end if;
  perform set_config('app.exam_approval', 'on', true);
  update public.exam_tests
  set approval_status = 'submitted', submitted_at = now(), submitted_by = auth.uid(), review_note = null
  where id = p_test;
  perform set_config('app.exam_approval', '', true);
  insert into public.exam_test_events (test_id, action, note, detail, done_by, done_by_name)
  values (p_test, 'submitted', nullif(btrim(coalesce(p_note, '')), ''),
          jsonb_build_object('due', public.exam_questions_due(t.academic_term_id)), auth.uid(), public.exam_actor_name());
end;
$$;

revoke all on function public.exam_submit_test(uuid, text) from public, anon;
grant execute on function public.exam_submit_test(uuid, text) to authenticated;

-- Exam emails to staff (approved / sent back), with their own unsubscribe switch.
alter table public.email_preferences add column if not exists exams boolean not null default true;
alter table public.email_outbox drop constraint if exists email_outbox_category_check;
alter table public.email_outbox add constraint email_outbox_category_check
  check (category in ('notification', 'message', 'announcement', 'test', 'spending', 'exam'));

create or replace function public.email_address_for(p_user uuid, p_category text)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select u.email
  from auth.users u
  left join public.email_preferences p on p.user_id = u.id
  where u.id = p_user
    and u.email is not null and u.email like '%@%'
    and case p_category
          when 'notification' then coalesce(p.notifications, true)
          when 'message' then coalesce(p.messages, true)
          when 'announcement' then coalesce(p.announcements, true)
          when 'spending' then coalesce(p.spending, true)
          when 'exam' then coalesce(p.exams, true)
          else true
        end;
$$;

-- Admins approve (after checking the 20%/80% split) or send back with comments. The teacher is emailed.
create or replace function public.exam_review_test(p_test uuid, p_decision text, p_note text default null, p_split_checked boolean default false)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.exam_tests%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_to uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins approve exam questions.';
  end if;
  if p_decision not in ('approve', 'return') then
    raise exception 'Choose Approve or Send back.';
  end if;
  select * into t from public.exam_tests where id = p_test for update;
  if t.id is null then
    raise exception 'That test was not found.';
  end if;
  if t.approval_status = 'approved' and p_decision = 'approve' then
    raise exception 'This test is already approved.';
  end if;
  if p_decision = 'return' and (v_note is null or length(v_note) < 5) then
    raise exception 'Say what needs changing, so the teacher knows what to correct.';
  end if;
  if p_decision = 'approve' and not coalesce(p_split_checked, false) then
    raise exception 'Tick that you checked the questions are 20%% from past work and 80%% from this term.';
  end if;
  if not exists (select 1 from public.exam_questions q where q.test_id = p_test and q.active) then
    raise exception 'This test has no questions yet.';
  end if;

  perform set_config('app.exam_approval', 'on', true);
  update public.exam_tests
  set approval_status = case when p_decision = 'approve' then 'approved' else 'returned' end,
      reviewed_at = now(), reviewed_by = auth.uid(), review_note = v_note
  where id = p_test;
  perform set_config('app.exam_approval', '', true);
  insert into public.exam_test_events (test_id, action, note, done_by, done_by_name)
  values (p_test, case when p_decision = 'approve' then 'approved' else 'returned' end, v_note, auth.uid(), public.exam_actor_name());

  v_to := coalesce(t.submitted_by, t.created_by);
  if v_to is not null and v_to <> auth.uid() then
    perform public.email_enqueue(
      v_to, 'exam',
      case when p_decision = 'approve' then 'Exam questions approved: ' || t.name else 'Exam questions sent back: ' || t.name end,
      case when p_decision = 'approve' then 'Your exam questions were approved' else 'Your exam questions need changes' end,
      case when p_decision = 'approve' then 'The test can now be opened to learners in a session.' else 'Comments: ' || v_note end,
      '/admin/exams/tests/' || t.id::text, t.id, 2
    );
  end if;
end;
$$;

revoke all on function public.exam_review_test(uuid, text, text, boolean) from public, anon;
grant execute on function public.exam_review_test(uuid, text, text, boolean) to authenticated;


-- ===== From migrations/20261125_exam_private_papers_auto_open.sql =====
-- Exams: private papers, and open to learners as soon as approved (25 Nov 2026, issues12.docx). Run after 20261124c_exam_close_schedule.sql. Safe to run twice.
--
-- 1. Each teacher's papers are private: a teacher sees, changes and schedules only the tests they created. Admins
--    see and manage all of them, and can hand a paper to another teacher (change its owner). Before, every teacher
--    of the same subject could open, change and delete each other's papers.
--    Other teachers can't see its name either.
-- 2. A session can be set "Open to learners" before its test is approved. Learners only see it (and its questions)
--    once the test is approved, so approval opens it with no second step. Changing an approved test is still
--    refused while learners can see it.
-- A learner who is cut off (power, network, closed browser, signed out) still comes back locked: the session's
-- conductor or staff unlock them, then they carry on with their saved answers and time (the user, 25 Nov 2026).

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Private papers
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.can_manage_test(p_test uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    coalesce(public.is_admin(), false)
    or (
      public.current_role() = 'teacher'
      and exists (select 1 from public.exam_tests t where t.id = p_test and t.created_by = auth.uid())
    );
$$;

drop policy if exists exam_tests_staff_all on public.exam_tests;
create policy exam_tests_staff_all
  on public.exam_tests
  for all
  to authenticated
  using (
    coalesce(public.is_admin(), false)
    or (public.current_role() = 'teacher' and created_by = auth.uid())
  )
  with check (
    coalesce(public.is_admin(), false)
    or (public.current_role() = 'teacher' and created_by = auth.uid() and public.teacher_teaches_subject(subject_id))
  );

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Learners see a session only once its test is approved
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.exam_test_approved(p_test uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((select approval_status = 'approved' from public.exam_tests where id = p_test), false);
$$;
revoke all on function public.exam_test_approved(uuid) from public, anon;
grant execute on function public.exam_test_approved(uuid) to authenticated;

drop trigger if exists exam_sessions_need_approval on public.exam_test_sessions;

create or replace function public.can_student_view_session(session_uuid uuid) returns boolean
language sql stable parallel safe
as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and (s.class_id is null or s.class_id = st.class_id)
      and (
        (s.status = 'active' and public.exam_test_approved(s.test_id)
          and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now()))
        or s.results_released_at is not null
      )
  );
$$;

create or replace function public.can_student_access_session(session_uuid uuid) returns boolean
language sql stable parallel safe
as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and s.status = 'active'
      and public.exam_test_approved(s.test_id)
      and (s.class_id is null or s.class_id = st.class_id)
      and (s.starts_at is null or s.starts_at <= now())
      and (s.ends_at is null or s.ends_at >= now())
  );
$$;

drop policy if exists exam_sessions_student_select on public.exam_test_sessions;
create policy exam_sessions_student_select
  on public.exam_test_sessions
  for select
  to authenticated
  using (
    exists(
      select 1
      from public.student_user_links sul
      inner join public.students st on st.id = sul.student_id
      where sul.user_id = auth.uid()
        and exam_test_sessions.active = true
        and (exam_test_sessions.class_id is null or exam_test_sessions.class_id = st.class_id)
        and (
          (exam_test_sessions.status = 'active' and public.exam_test_approved(exam_test_sessions.test_id)
            and (exam_test_sessions.starts_at is null or exam_test_sessions.starts_at <= now())
            and (exam_test_sessions.ends_at is null or exam_test_sessions.ends_at >= now()))
          or exam_test_sessions.results_released_at is not null
        )
    )
  );

drop policy if exists exam_questions_student_select on public.exam_questions;
create policy exam_questions_student_select
  on public.exam_questions
  for select
  to authenticated
  using (
    coalesce(public.can_manage_test(test_id), false)
    or exists(
      select 1
      from public.exam_test_sessions s
      inner join public.student_user_links sul on sul.user_id = auth.uid()
      inner join public.students st on st.id = sul.student_id
      where s.test_id = exam_questions.test_id
        and s.active = true
        and (s.class_id is null or s.class_id = st.class_id)
        and (
          (s.status = 'active' and public.exam_test_approved(s.test_id)
            and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now()))
          or s.results_released_at is not null
        )
    )
  );

create or replace function public.portal_student_exam_sessions()
returns table (
  id uuid,
  test_id uuid,
  test_name text,
  duration_minutes int,
  class_id uuid,
  class_level text,
  class_name text,
  starts_at timestamptz,
  ends_at timestamptz,
  requires_secret_code boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select
    s.id, s.test_id, t.name, t.duration_minutes, s.class_id, c.level::text, c.name,
    s.starts_at, s.ends_at, s.requires_secret_code
  from public.student_user_links sul
  join public.students st on st.id = sul.student_id
  join public.exam_test_sessions s
    on s.active = true
   and s.status = 'active'
   and (s.class_id is null or s.class_id = st.class_id)
   and (s.starts_at is null or s.starts_at <= now())
   and (s.ends_at is null or s.ends_at >= now())
  join public.exam_tests t on t.id = s.test_id and t.approval_status = 'approved'
  left join public.classes c on c.id = s.class_id
  where sul.user_id = auth.uid()
  order by s.starts_at desc nulls last, t.name
  limit 100;
$$;
revoke all on function public.portal_student_exam_sessions() from public;
grant execute on function public.portal_student_exam_sessions() to authenticated;

-- Changing a test is refused only while learners can actually see it (approved and open). A submitted test that
-- is changed simply goes back to draft.
create or replace function public.exam_open_to_learners(p_test uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.exam_test_approved(p_test) and exists (
    select 1 from public.exam_test_sessions s
    where s.test_id = p_test and s.active and s.status = 'active'
      and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now())
  );
$$;
revoke all on function public.exam_open_to_learners(uuid) from public, anon, authenticated;

create or replace function public.exam_tests_approval_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('app.exam_approval', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.approval_status := 'draft';
    new.submitted_at := null; new.submitted_by := null;
    new.reviewed_at := null; new.reviewed_by := null; new.review_note := null;
    return new;
  end if;
  if new.approval_status is distinct from old.approval_status
     or new.submitted_at is distinct from old.submitted_at or new.submitted_by is distinct from old.submitted_by
     or new.reviewed_at is distinct from old.reviewed_at or new.reviewed_by is distinct from old.reviewed_by
     or new.review_note is distinct from old.review_note then
    raise exception 'Use Send for approval, Approve or Send back to change a test''s approval.';
  end if;
  if old.approval_status in ('submitted', 'approved')
     and (new.duration_minutes is distinct from old.duration_minutes or new.subject_id is distinct from old.subject_id) then
    if public.exam_open_to_learners(old.id) then
      raise exception 'Learners can see this test now. Set its session to draft first, then change the test.';
    end if;
    new.approval_status := 'draft';
    insert into public.exam_test_events (test_id, action, note, done_by, done_by_name)
    values (old.id, 'back_to_draft', 'Time or subject changed', auth.uid(), public.exam_actor_name());
  end if;
  return new;
end;
$$;

create or replace function public.exam_questions_approval_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_test uuid;
  v_status text;
begin
  if tg_table_name = 'exam_question_solutions' then
    select q.test_id into v_test from public.exam_questions q where q.id = coalesce(new.question_id, old.question_id);
  else
    v_test := coalesce(new.test_id, old.test_id);
  end if;
  select approval_status into v_status from public.exam_tests where id = v_test;
  if v_status in ('submitted', 'approved') then
    if public.exam_open_to_learners(v_test) then
      raise exception 'Learners can see this test now. Set its session to draft first, then change the questions.';
    end if;
    perform set_config('app.exam_approval', 'on', true);
    update public.exam_tests set approval_status = 'draft' where id = v_test;
    perform set_config('app.exam_approval', '', true);
    insert into public.exam_test_events (test_id, action, note, done_by, done_by_name)
    values (v_test, 'back_to_draft', 'Questions changed', auth.uid(), public.exam_actor_name());
  end if;
  return coalesce(new, old);
end;
$$;


-- Test names and descriptions: the teacher who owns the paper, admins, other staff (to run exam rooms and lists),
-- conductors of a session for it, and learners who can see a session for it. Before, any signed-in account could
-- read every test's name and description.
create or replace function public.exam_can_see_test(p_test uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() <> 'teacher')
    or exists (select 1 from public.exam_tests t where t.id = p_test and t.created_by = auth.uid())
    or exists (select 1 from public.exam_test_sessions s where s.test_id = p_test and coalesce(public.can_conduct_session(s.id), false))
    or exists (select 1 from public.exam_test_sessions s where s.test_id = p_test and coalesce(public.can_student_view_session(s.id), false));
$$;
revoke all on function public.exam_can_see_test(uuid) from public, anon;
grant execute on function public.exam_can_see_test(uuid) to authenticated;

drop policy if exists exam_tests_student_select on public.exam_tests;
create policy exam_tests_student_select
  on public.exam_tests
  for select
  to authenticated
  using (coalesce(public.exam_can_see_test(id), false));


-- ===== From migrations/20261125b_students_class_link.sql =====
-- Restore the link from a learner to their class (25 Nov 2026). Safe to run twice.
--
-- Why: the live database had no foreign key from students.class_id to classes, although docs/schema.sql has one
-- (students_class_id_fkey). Without it, any query that reads a learner together with their class
-- ("students … classes(name)") fails with "Could not find a relationship between 'students' and 'classes'".
-- That broke: creating learners' portal accounts, the learner and parent portal home pages, and "Recent payments"
-- on the admin dashboard.
--
-- NOT VALID adds the link for every new and changed row without checking the rows already there, so it can't fail on
-- an old learner whose class was deleted, and it changes no data. The check at the end lists any such learners; once
-- they are fixed (or if there are none), the last statement can validate the link.

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'students_class_id_fkey' and conrelid = 'public.students'::regclass
  ) then
    alter table public.students
      add constraint students_class_id_fkey
      foreign key (class_id) references public.classes(id) on delete set null
      not valid;
  end if;
end;
$$;

-- Tell the API about the new link straight away.
notify pgrst, 'reload schema';

-- Learners whose class no longer exists (should be none). Fix them on their page (choose a class), then run:
--   alter table public.students validate constraint students_class_id_fkey;
select s.id, s.first_name, s.last_name, s.admission_number, s.class_id
from public.students s
where s.class_id is not null and not exists (select 1 from public.classes c where c.id = s.class_id);


-- ===== From migrations/20261125c_exam_questions_fast_learner_check.sql =====
-- Learners could not see their exam questions: the request timed out (25 Nov 2026). Safe to run twice.
--
-- Why: the read rule on exam_questions decided, for every question, whether the learner had an open session for the
-- test by joining exam_test_sessions, student_user_links and students inside the rule. Each of those tables has its
-- own read rules (with permission functions per row), so the check multiplied and ran past the website's statement
-- time limit ("canceling statement due to statement timeout"). The page showed "0 of 0 answered". In the SQL editor
-- (no time limit) the same check said yes, which hid the cause.
--
-- Fix: one security definer function per question does the learner check directly with indexed lookups and no
-- nested read rules. Same meaning as before: an approved test in an open session for the learner's class (or for
-- every class), within its dates; or a session whose results were released (questions and, for solutions, answers).

create or replace function public.learner_sees_test(p_test uuid, p_released_only boolean default false)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.student_user_links sul
    join public.students st on st.id = sul.student_id
    join public.exam_test_sessions s
      on s.test_id = p_test
     and s.active = true
     and (s.class_id is null or s.class_id = st.class_id)
    where sul.user_id = auth.uid()
      and (
        s.results_released_at is not null
        or (
          not p_released_only
          and s.status = 'active'
          and (s.starts_at is null or s.starts_at <= now())
          and (s.ends_at is null or s.ends_at >= now())
          and exists (select 1 from public.exam_tests t where t.id = p_test and t.approval_status = 'approved')
        )
      )
  );
$$;

revoke all on function public.learner_sees_test(uuid, boolean) from public, anon;
grant execute on function public.learner_sees_test(uuid, boolean) to authenticated;

drop policy if exists exam_questions_student_select on public.exam_questions;
create policy exam_questions_student_select
  on public.exam_questions
  for select
  to authenticated
  using (
    coalesce(public.learner_sees_test(test_id), false)
    or coalesce(public.can_manage_test(test_id), false)
  );

drop policy if exists exam_question_solutions_student_select on public.exam_question_solutions;
create policy exam_question_solutions_student_select
  on public.exam_question_solutions
  for select
  to authenticated
  using (
    exists (
      select 1 from public.exam_questions q
      where q.id = exam_question_solutions.question_id
        and (coalesce(public.learner_sees_test(q.test_id, true), false) or coalesce(public.can_manage_test(q.test_id), false))
    )
  );

create index if not exists exam_tests_id_approval_idx on public.exam_tests (id) where approval_status = 'approved';


-- ===== From migrations/20261125d_exam_rules_speed.sql =====
-- Exam pages were slow (15-20 s) and sometimes timed out ("This exam isn't available") (25 Nov 2026). Safe to run
-- twice. Same meaning as before; only faster.
--
-- Why: the read rules on exam sessions, tests, questions and attempts called permission functions (who is this:
-- staff? admin? conductor? which classes?) once for every row, and the learner rule joined other tables that have
-- their own rules. With ~100 sessions and ~200 tests that multiplied on every page.
-- Fix: the "who is asking" part is wrapped in (select …), which Postgres works out once per request, so a learner's
-- request skips the staff and conductor checks at once; the learner's own check is one security definer function.

-- Who is asking, worked out once per request.
create or replace function public.exam_viewer_kind()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p.role::text in ('admin', 'super_admin') then 'admin'
    when p.role::text = 'teacher' then 'teacher'
    when p.role::text in ('front_desk', 'nurse') then 'staff'
    when exists (select 1 from public.exam_conductor_user_links l where l.user_id = auth.uid()) then 'conductor'
    when exists (select 1 from public.student_user_links sul where sul.user_id = auth.uid()) then 'learner'
    else 'other'
  end
  from (select 1) one
  left join public.profiles p on p.id = auth.uid();
$$;
revoke all on function public.exam_viewer_kind() from public, anon;
grant execute on function public.exam_viewer_kind() to authenticated;

-- A learner can see this session (open for their class and approved, or results released).
create or replace function public.learner_sees_session(p_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.exam_test_sessions s
    join public.student_user_links sul on sul.user_id = auth.uid()
    join public.students st on st.id = sul.student_id
    where s.id = p_session
      and s.active = true
      and (s.class_id is null or s.class_id = st.class_id)
      and (
        s.results_released_at is not null
        or (
          s.status = 'active'
          and (s.starts_at is null or s.starts_at <= now())
          and (s.ends_at is null or s.ends_at >= now())
          and exists (select 1 from public.exam_tests t where t.id = s.test_id and t.approval_status = 'approved')
        )
      )
  );
$$;
revoke all on function public.learner_sees_session(uuid) from public, anon;
grant execute on function public.learner_sees_session(uuid) to authenticated;

-- Sessions
drop policy if exists exam_sessions_student_select on public.exam_test_sessions;
create policy exam_sessions_student_select on public.exam_test_sessions
  for select to authenticated
  using ((select public.exam_viewer_kind()) = 'learner' and public.learner_sees_session(id));

drop policy if exists exam_sessions_staff_select on public.exam_test_sessions;
create policy exam_sessions_staff_select on public.exam_test_sessions
  for select to authenticated
  using ((select public.exam_viewer_kind()) in ('admin', 'teacher', 'staff'));

drop policy if exists exam_sessions_manage on public.exam_test_sessions;
create policy exam_sessions_manage on public.exam_test_sessions
  for all to authenticated
  using ((select public.exam_viewer_kind()) in ('admin', 'teacher') and coalesce(public.can_schedule_test(test_id, class_id), false))
  with check ((select public.exam_viewer_kind()) in ('admin', 'teacher') and coalesce(public.can_schedule_test(test_id, class_id), false));

drop policy if exists exam_sessions_conductor_select on public.exam_test_sessions;
create policy exam_sessions_conductor_select on public.exam_test_sessions
  for select to authenticated
  using ((select public.exam_viewer_kind()) = 'conductor' and coalesce(public.can_conduct_session(id), false));

-- Tests (names and descriptions)
drop policy if exists exam_tests_student_select on public.exam_tests;
create policy exam_tests_student_select on public.exam_tests
  for select to authenticated
  using (
    case (select public.exam_viewer_kind())
      when 'admin' then true
      when 'staff' then true
      when 'teacher' then created_by = auth.uid()
      when 'conductor' then exists (select 1 from public.exam_test_sessions s where s.test_id = exam_tests.id and coalesce(public.can_conduct_session(s.id), false))
      when 'learner' then exists (select 1 from public.exam_test_sessions s where s.test_id = exam_tests.id and public.learner_sees_session(s.id))
      else false
    end
  );

-- Questions and answers: the learner check first, the staff check only for staff.
drop policy if exists exam_questions_student_select on public.exam_questions;
create policy exam_questions_student_select on public.exam_questions
  for select to authenticated
  using (
    case (select public.exam_viewer_kind())
      when 'learner' then coalesce(public.learner_sees_test(test_id), false)
      when 'admin' then true
      when 'teacher' then coalesce(public.can_manage_test(test_id), false)
      else false
    end
  );

drop policy if exists exam_question_solutions_student_select on public.exam_question_solutions;
create policy exam_question_solutions_student_select on public.exam_question_solutions
  for select to authenticated
  using (
    case (select public.exam_viewer_kind())
      when 'learner' then exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and coalesce(public.learner_sees_test(q.test_id, true), false))
      when 'admin' then true
      when 'teacher' then exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and coalesce(public.can_manage_test(q.test_id), false))
      else false
    end
  );

-- The "staff can change" rules also run on every read; only admins and teachers get past the first check.
drop policy if exists exam_questions_staff_all on public.exam_questions;
create policy exam_questions_staff_all on public.exam_questions
  for all to authenticated
  using ((select public.exam_viewer_kind()) in ('admin', 'teacher') and coalesce(public.can_manage_test(test_id), false))
  with check ((select public.exam_viewer_kind()) in ('admin', 'teacher') and coalesce(public.can_manage_test(test_id), false));

drop policy if exists exam_question_solutions_staff_all on public.exam_question_solutions;
create policy exam_question_solutions_staff_all on public.exam_question_solutions
  for all to authenticated
  using (
    (select public.exam_viewer_kind()) in ('admin', 'teacher')
    and exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and coalesce(public.can_manage_test(q.test_id), false))
  )
  with check (
    (select public.exam_viewer_kind()) in ('admin', 'teacher')
    and exists (select 1 from public.exam_questions q where q.id = exam_question_solutions.question_id and coalesce(public.can_manage_test(q.test_id), false))
  );

drop policy if exists exam_tests_staff_all on public.exam_tests;
create policy exam_tests_staff_all on public.exam_tests
  for all to authenticated
  using (
    (select public.exam_viewer_kind()) = 'admin'
    or ((select public.exam_viewer_kind()) = 'teacher' and created_by = auth.uid())
  )
  with check (
    (select public.exam_viewer_kind()) = 'admin'
    or ((select public.exam_viewer_kind()) = 'teacher' and created_by = auth.uid() and public.teacher_teaches_subject(subject_id))
  );


-- ===== From migrations/20261125e_exam_session_class_required.sql =====
-- Every exam session must be for one class (25 Nov 2026). Safe to run twice.
--
-- Why: a session with no class was open to every learner in the school, so a JS2 paper could be opened by a Year 5
-- learner. Sessions were being scheduled without a class by mistake (10 were open that way on 25 Nov).
-- Decided by the user: a class is required, and existing sessions without one are hidden from learners until an
-- admin picks the class (they come back as soon as it is set). A paper for several classes gets one session each.
--
-- 1. New sessions, and changes to a session's class, must name a class. A trigger rather than a check constraint
--    so that old sessions with no class can still be released, closed or handed in by the school's own functions.
-- 2. Every learner check now needs the session's class to be the learner's class ("no class" no longer means
--    "every class").

create or replace function public.exam_sessions_need_class()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.class_id is null and (tg_op = 'INSERT' or old.class_id is not null) then
    raise exception 'Choose the class that sits this exam.' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists exam_sessions_need_class on public.exam_test_sessions;
create trigger exam_sessions_need_class
  before insert or update of class_id on public.exam_test_sessions
  for each row execute function public.exam_sessions_need_class();

create or replace function public.can_student_view_session_results(session_uuid uuid) returns boolean
language sql stable parallel safe
as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and s.class_id = st.class_id
      and s.results_released_at is not null
  );
$$;

create or replace function public.can_student_view_session(session_uuid uuid) returns boolean
language sql stable parallel safe
as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and s.class_id = st.class_id
      and (
        (s.status = 'active' and public.exam_test_approved(s.test_id)
          and (s.starts_at is null or s.starts_at <= now()) and (s.ends_at is null or s.ends_at >= now()))
        or s.results_released_at is not null
      )
  );
$$;

create or replace function public.can_student_access_session(session_uuid uuid) returns boolean
language sql stable parallel safe
as $$
  select exists(
    select 1
    from public.exam_test_sessions s
    inner join public.student_user_links sul on sul.user_id = auth.uid()
    inner join public.students st on st.id = sul.student_id
    where s.id = session_uuid
      and s.active = true
      and s.status = 'active'
      and public.exam_test_approved(s.test_id)
      and s.class_id = st.class_id
      and (s.starts_at is null or s.starts_at <= now())
      and (s.ends_at is null or s.ends_at >= now())
  );
$$;

create or replace function public.portal_student_exam_sessions()
returns table (
  id uuid,
  test_id uuid,
  test_name text,
  duration_minutes int,
  class_id uuid,
  class_level text,
  class_name text,
  starts_at timestamptz,
  ends_at timestamptz,
  requires_secret_code boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select
    s.id, s.test_id, t.name, t.duration_minutes, s.class_id, c.level::text, c.name,
    s.starts_at, s.ends_at, s.requires_secret_code
  from public.student_user_links sul
  join public.students st on st.id = sul.student_id
  join public.exam_test_sessions s
    on s.active = true
   and s.status = 'active'
   and s.class_id = st.class_id
   and (s.starts_at is null or s.starts_at <= now())
   and (s.ends_at is null or s.ends_at >= now())
  join public.exam_tests t on t.id = s.test_id and t.approval_status = 'approved'
  left join public.classes c on c.id = s.class_id
  where sul.user_id = auth.uid()
  order by s.starts_at desc nulls last, t.name
  limit 100;
$$;
revoke all on function public.portal_student_exam_sessions() from public;
grant execute on function public.portal_student_exam_sessions() to authenticated;

create or replace function public.learner_sees_test(p_test uuid, p_released_only boolean default false)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.student_user_links sul
    join public.students st on st.id = sul.student_id
    join public.exam_test_sessions s
      on s.test_id = p_test
     and s.active = true
     and s.class_id = st.class_id
    where sul.user_id = auth.uid()
      and (
        s.results_released_at is not null
        or (
          not p_released_only
          and s.status = 'active'
          and (s.starts_at is null or s.starts_at <= now())
          and (s.ends_at is null or s.ends_at >= now())
          and exists (select 1 from public.exam_tests t where t.id = p_test and t.approval_status = 'approved')
        )
      )
  );
$$;
revoke all on function public.learner_sees_test(uuid, boolean) from public, anon;
grant execute on function public.learner_sees_test(uuid, boolean) to authenticated;

create or replace function public.learner_sees_session(p_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.exam_test_sessions s
    join public.student_user_links sul on sul.user_id = auth.uid()
    join public.students st on st.id = sul.student_id
    where s.id = p_session
      and s.active = true
      and s.class_id = st.class_id
      and (
        s.results_released_at is not null
        or (
          s.status = 'active'
          and (s.starts_at is null or s.starts_at <= now())
          and (s.ends_at is null or s.ends_at >= now())
          and exists (select 1 from public.exam_tests t where t.id = s.test_id and t.approval_status = 'approved')
        )
      )
  );
$$;
revoke all on function public.learner_sees_session(uuid) from public, anon;
grant execute on function public.learner_sees_session(uuid) to authenticated;

-- After running: the sessions that now need a class (admins set it under Exams > Sessions).
select s.id, t.name as test, s.status, s.starts_at, s.ends_at
from public.exam_test_sessions s
left join public.exam_tests t on t.id = s.test_id
where s.class_id is null and s.active
order by s.ends_at desc nulls first;


-- ===== From migrations/20261127_exam_unapprove.sql =====
-- Unapprove an exam paper (see docs/migrations/20261127_exam_unapprove.sql)

alter table public.exam_test_events drop constraint if exists exam_test_events_action_check;
alter table public.exam_test_events add constraint exam_test_events_action_check
  check (action in ('submitted', 'approved', 'returned', 'back_to_draft', 'unapproved'));

-- The reasons, in the words staff read. Unknown codes give null.
create or replace function public.exam_unapprove_reason_label(p_reason text)
returns text
language sql
immutable
set search_path = public
as $$
  select case p_reason
    when 'wrong_answer' then 'A correct answer is wrong or missing'
    when 'question_error' then 'A question or its options have a mistake'
    when 'format' then 'The paper doesn''t follow the policy format'
    when 'repeated' then 'Questions repeat an earlier examination'
    when 'syllabus' then 'Not 20% past work and 80% this term''s syllabus'
    when 'wrong_details' then 'Wrong subject, term or time allowed'
    when 'other' then 'Other'
  end;
$$;
revoke all on function public.exam_unapprove_reason_label(text) from public, anon;
grant execute on function public.exam_unapprove_reason_label(text) to authenticated;

create or replace function public.exam_unapprove_test(p_test uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.exam_tests%rowtype;
  v_label text := public.exam_unapprove_reason_label(p_reason);
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_writing int;
  v_sat int;
  v_sessions int;
  v_released int;
  v_text text;
  v_to uuid;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can unapprove exam questions.';
  end if;
  if v_label is null then
    raise exception 'Choose why you are unapproving this paper.';
  end if;
  if p_reason = 'other' and (v_note is null or length(v_note) < 5) then
    raise exception 'Say what is wrong, so the teacher knows what to fix.';
  end if;
  if p_reason <> 'other' then
    v_note := null; -- only "Other" takes free text
  end if;

  select * into t from public.exam_tests where id = p_test for update;
  if t.id is null then
    raise exception 'That test was not found.';
  end if;
  if t.approval_status <> 'approved' then
    raise exception 'This paper isn''t approved, so there is nothing to unapprove.';
  end if;

  select count(*) filter (where a.submitted_at is null),
         count(*) filter (where a.submitted_at is not null)
  into v_writing, v_sat
  from public.exam_attempts a
  join public.exam_test_sessions s on s.id = a.session_id
  where s.test_id = p_test and s.active;
  if v_writing > 0 then
    raise exception 'Learners are still writing this paper (% not handed in). Wait until they finish, or use Hand in everyone in the exam room, then unapprove it.', v_writing;
  end if;

  select count(*) filter (where s.results_released_at is null and (s.ends_at is null or s.ends_at >= now())),
         count(*) filter (where s.results_released_at is not null)
  into v_sessions, v_released
  from public.exam_test_sessions s
  where s.test_id = p_test and s.active;

  v_text := case when p_reason = 'other' then v_note else v_label end;

  perform set_config('app.exam_approval', 'on', true);
  update public.exam_tests
  set approval_status = 'returned', reviewed_at = now(), reviewed_by = auth.uid(),
      review_note = 'Approval taken back: ' || v_text
  where id = p_test;
  perform set_config('app.exam_approval', '', true);

  insert into public.exam_test_events (test_id, action, note, detail, done_by, done_by_name)
  values (p_test, 'unapproved', v_text,
          jsonb_build_object('reason', p_reason, 'reason_label', v_label, 'learners_sat', v_sat,
                             'sessions_waiting', v_sessions, 'results_released', v_released),
          auth.uid(), public.exam_actor_name());

  v_to := coalesce(t.submitted_by, t.created_by);
  if v_to is not null and v_to <> auth.uid() then
    perform public.email_enqueue(
      v_to, 'exam',
      'Exam questions sent back: ' || t.name,
      'Approval of your exam questions was taken back',
      'Reason: ' || v_text || '. Learners can''t open this paper until it is approved again. '
        || case when v_sat > 0
             then v_sat || ' learner' || case when v_sat = 1 then ' has' else 's have' end
                  || ' already sat it; their answers and marks are kept. Its questions are locked, so use Duplicate to make a corrected copy and send that for approval.'
             else 'Make the changes, then send it for approval again.'
           end,
      '/admin/exams/tests/' || t.id::text, t.id, 2
    );
  end if;
end;
$$;

revoke all on function public.exam_unapprove_test(uuid, text, text) from public, anon;
grant execute on function public.exam_unapprove_test(uuid, text, text) to authenticated;

-- Learners' answers are never deleted with a question.
create or replace function public.exam_questions_keep_answered()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (select 1 from public.exam_attempt_answers a where a.question_id = old.id) then
    raise exception 'Learners have answered this question, so it can''t be deleted. Untick Active to take it off the paper instead.';
  end if;
  return old;
end;
$$;
revoke all on function public.exam_questions_keep_answered() from public, anon, authenticated;

drop trigger if exists exam_questions_keep_answered on public.exam_questions;
create trigger exam_questions_keep_answered
  before delete on public.exam_questions
  for each row execute function public.exam_questions_keep_answered();


-- ===== From migrations/20261127b_exam_session_list_and_codes.sql =====
-- Exam session list names and secret codes (see docs/migrations/20261127b_exam_session_list_and_codes.sql)

-- 1. Which sessions a teacher sees.
create or replace function public.teacher_sees_session(p_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.exam_test_sessions s
    join public.exam_tests t on t.id = s.test_id
    where s.id = p_session
      and (
        t.created_by = auth.uid()
        or (s.class_id is not null and coalesce(public.teacher_has_class(s.class_id), false))
        or (s.class_id is not null and coalesce(public.teacher_teaches(s.class_id, t.subject_id), false))
        or coalesce(public.can_conduct_session(s.id), false)
      )
  );
$$;
revoke all on function public.teacher_sees_session(uuid) from public, anon;
grant execute on function public.teacher_sees_session(uuid) to authenticated;

drop policy if exists exam_sessions_staff_select on public.exam_test_sessions;
create policy exam_sessions_staff_select on public.exam_test_sessions
  for select to authenticated
  using (
    case (select public.exam_viewer_kind())
      when 'admin' then true
      when 'staff' then true
      when 'teacher' then public.teacher_sees_session(id)
      else false
    end
  );

-- 2. Names, class and (for the right people) the secret code.
drop function if exists public.exam_session_details(uuid[]);
create or replace function public.exam_session_details(p_sessions uuid[])
returns table (
  session_id uuid,
  test_name text,
  subject_name text,
  class_level text,
  class_name text,
  secret_code text,
  can_change boolean,
  approved boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_kind text := public.exam_viewer_kind();
  v_admin boolean := coalesce(public.is_admin(), false);
begin
  if p_sessions is null or cardinality(p_sessions) = 0 then
    return;
  end if;
  if cardinality(p_sessions) > 500 then
    raise exception 'Ask for 500 sessions or fewer at a time.';
  end if;
  return query
  select s.id,
         t.name,
         sub.name,
         c.level::text,
         c.name,
         case
           when v_admin or t.created_by = auth.uid() or coalesce(public.can_conduct_session(s.id), false) then s.secret_code
         end,
         v_admin or (v_kind = 'teacher' and coalesce(public.can_schedule_test(s.test_id, s.class_id), false)),
         t.approval_status = 'approved'
  from public.exam_test_sessions s
  join public.exam_tests t on t.id = s.test_id
  left join public.subjects sub on sub.id = t.subject_id
  left join public.classes c on c.id = s.class_id
  where s.id = any(p_sessions)
    and case v_kind
          when 'admin' then true
          when 'staff' then true
          when 'teacher' then public.teacher_sees_session(s.id)
          when 'conductor' then coalesce(public.can_conduct_session(s.id), false)
          else false
        end;
end;
$$;
revoke all on function public.exam_session_details(uuid[]) from public, anon;
grant execute on function public.exam_session_details(uuid[]) to authenticated;

-- 3. Hide the secret_code column from direct reads. A column can only be hidden by granting select on every other
--    column, so a column added later needs its own "grant select (col)" (see the cbt-exams skill).
revoke select on public.exam_test_sessions from anon, authenticated;
do $$
declare
  v_cols text;
begin
  select string_agg(quote_ident(column_name), ', ' order by ordinal_position)
  into v_cols
  from information_schema.columns
  where table_schema = 'public' and table_name = 'exam_test_sessions' and column_name <> 'secret_code';
  execute format('grant select (%s) on public.exam_test_sessions to authenticated', v_cols);
end;
$$;


-- ===== From migrations/20261127c_exam_session_code_required.sql =====
-- A session that needs a secret code must have one (see docs/migrations/20261127c_exam_session_code_required.sql)

create or replace function public.exam_sessions_need_code()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if coalesce(new.requires_secret_code, false) and nullif(btrim(coalesce(new.secret_code, '')), '') is null then
    raise exception 'Type the secret code learners will use, or untick ''Require secret code to start''.'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

drop trigger if exists exam_sessions_need_code on public.exam_test_sessions;
create trigger exam_sessions_need_code
  before insert or update of requires_secret_code, secret_code on public.exam_test_sessions
  for each row execute function public.exam_sessions_need_code();

drop function if exists public.exam_session_details(uuid[]);
create or replace function public.exam_session_details(p_sessions uuid[])
returns table (
  session_id uuid,
  test_name text,
  subject_name text,
  class_level text,
  class_name text,
  secret_code text,
  can_change boolean,
  approved boolean,
  code_set boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_kind text := public.exam_viewer_kind();
  v_admin boolean := coalesce(public.is_admin(), false);
begin
  if p_sessions is null or cardinality(p_sessions) = 0 then
    return;
  end if;
  if cardinality(p_sessions) > 500 then
    raise exception 'Ask for 500 sessions or fewer at a time.';
  end if;
  return query
  select s.id,
         t.name,
         sub.name,
         c.level::text,
         c.name,
         case
           when v_admin or t.created_by = auth.uid() or coalesce(public.can_conduct_session(s.id), false) then s.secret_code
         end,
         v_admin or (v_kind = 'teacher' and coalesce(public.can_schedule_test(s.test_id, s.class_id), false)),
         t.approval_status = 'approved',
         nullif(btrim(coalesce(s.secret_code, '')), '') is not null
  from public.exam_test_sessions s
  join public.exam_tests t on t.id = s.test_id
  left join public.subjects sub on sub.id = t.subject_id
  left join public.classes c on c.id = s.class_id
  where s.id = any(p_sessions)
    and case v_kind
          when 'admin' then true
          when 'staff' then true
          when 'teacher' then public.teacher_sees_session(s.id)
          when 'conductor' then coalesce(public.can_conduct_session(s.id), false)
          else false
        end;
end;
$$;
revoke all on function public.exam_session_details(uuid[]) from public, anon;
grant execute on function public.exam_session_details(uuid[]) to authenticated;


-- ===== From migrations/20261127d_staff_attendance.sql =====
-- Staff attendance: signing in and out with location (see docs/migrations/20261127d_staff_attendance.sql)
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


-- ---------------------------------------------------------------------------------------------------------------
-- CBT exams after power cuts and network failures: moving exams, lock settings, answers saved in batches, set
-- aside / let back in / re-mark (see docs/migrations/20261130_exam_resilience.sql)
-- ---------------------------------------------------------------------------------------------------------------

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------------------------------------------------

alter table public.exam_test_sessions
  add column if not exists lock_away_seconds int default 10,
  add column if not exists lock_on_cutoff boolean not null default true;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'exam_test_sessions_lock_away_range') then
    alter table public.exam_test_sessions add constraint exam_test_sessions_lock_away_range
      check (lock_away_seconds is null or lock_away_seconds between 5 and 600);
  end if;
end $$;

comment on column public.exam_test_sessions.lock_away_seconds is
  'Seconds away from the exam page before the exam locks. Null = never locks for leaving (the clock keeps running).';
comment on column public.exam_test_sessions.lock_on_cutoff is
  'Lock when the page is cut off (power, network) for 45+ seconds. False = record it and carry on.';

-- secret_code is hidden by column grants (20261127b), so every new column needs its own grant.
grant select (lock_away_seconds, lock_on_cutoff) on public.exam_test_sessions to authenticated;

alter table public.exam_attempts
  add column if not exists lock_settings jsonb,
  add column if not exists set_aside_at timestamptz,
  add column if not exists set_aside_by uuid references auth.users(id) on delete set null,
  add column if not exists set_aside_by_name text,
  add column if not exists set_aside_reason text,
  add column if not exists set_aside_note text;

alter table public.exam_attempts drop constraint if exists exam_attempts_set_aside_reason_check;
alter table public.exam_attempts add constraint exam_attempts_set_aside_reason_check
  check (set_aside_reason is null or set_aside_reason in ('technical', 'answers_lost', 'wrong_paper', 'illness', 'other'));

comment on column public.exam_attempts.lock_settings is
  'Copy of the session''s lock settings when the learner started (on purpose: the conditions the exam was sat under).';

-- One current attempt per learner per session; set-aside attempts stay alongside it.
do $$
declare r record;
begin
  for r in
    select c.conname
    from pg_constraint c
    where c.conrelid = 'public.exam_attempts'::regclass and c.contype = 'u'
      and (select array_agg(a.attname::text order by a.attname)
           from unnest(c.conkey) k join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k)
          = array['session_id', 'student_id']
  loop
    execute format('alter table public.exam_attempts drop constraint %I', r.conname);
  end loop;
end $$;
create unique index if not exists exam_attempts_one_current
  on public.exam_attempts(session_id, student_id) where set_aside_at is null;

-- Unlocking after a move gets its own reason.
alter table public.exam_attempts drop constraint if exists exam_attempts_unlock_reason_check;
alter table public.exam_attempts add constraint exam_attempts_unlock_reason_check
  check (unlock_reason is null or unlock_reason in ('power_cut', 'network', 'device', 'left_page', 'rescheduled', 'other'));

alter table public.exam_attempt_answers
  add column if not exists client_rev bigint,
  add column if not exists saved_at timestamptz;

comment on column public.exam_attempt_answers.client_rev is
  'Version number from the learner''s device. A save only replaces the answer when its version is newer.';
comment on column public.exam_attempt_answers.saved_at is
  'When the learner''s latest version of this answer reached the school (marking does not change it).';

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Session history: moves and lock-setting changes
-- ---------------------------------------------------------------------------------------------------------------

create table if not exists public.exam_session_events (
  id uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.exam_test_sessions(id) on delete cascade,
  action text not null check (action in ('moved', 'lock_settings')),
  detail jsonb not null default '{}'::jsonb,
  reason text,
  note text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);

create index if not exists exam_session_events_session_idx on public.exam_session_events(session_id, created_at);

alter table public.exam_session_events enable row level security;

-- Staff and conductors who can see the session see its history (the session's own read rules decide). Not learners.
drop policy if exists exam_session_events_select on public.exam_session_events;
create policy exam_session_events_select
  on public.exam_session_events
  for select
  to authenticated
  using (
    (select public.exam_viewer_kind()) in ('admin', 'teacher', 'staff', 'conductor')
    and exists (select 1 from public.exam_test_sessions s where s.id = exam_session_events.session_id)
  );

revoke all on public.exam_session_events from anon;
revoke insert, update, delete, truncate on public.exam_session_events from authenticated;
grant select on public.exam_session_events to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Reason lists (same codes and words as src/lib/exam-resilience.ts)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.exam_move_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'power_cut' then 'Power cut'
    when 'network' then 'Internet or network problem'
    when 'clash' then 'Clash with another exam or event'
    when 'not_ready' then 'Room, computers or paper not ready'
    when 'school_closed' then 'School closed or the day changed'
    when 'other' then 'Another reason'
  end;
$$;

create or replace function public.exam_set_aside_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'technical' then 'Power, network or device failure'
    when 'answers_lost' then 'Answers were lost'
    when 'wrong_paper' then 'Sat the wrong paper or session'
    when 'illness' then 'Illness or emergency during the exam'
    when 'other' then 'Another reason'
  end;
$$;

create or replace function public.exam_lock_change_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'unstable' then 'Power or network unstable'
    when 'conditions' then 'Different conditions for this sitting'
    when 'usual' then 'Back to the school''s usual rule'
    when 'other' then 'Another reason'
  end;
$$;

create or replace function public.exam_remark_reason_label(p text)
returns text language sql immutable set search_path = public as $$
  select case p
    when 'answers_lost' then 'Checking after lost answers'
    when 'answer_key' then 'A correct answer was fixed'
    when 'manual_marking' then 'After marking written answers'
    when 'other' then 'Another reason'
  end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Marking: one function for every hand-in and re-mark
-- ---------------------------------------------------------------------------------------------------------------

-- Who may mark an attempt: admins and the paper's teacher (can_manage_test). A definite true/false.
create or replace function public.exam_can_mark_attempt(p_attempt uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select coalesce(public.can_manage_test(s.test_id), false)
    from public.exam_attempts a
    join public.exam_test_sessions s on s.id = a.session_id
    where a.id = p_attempt
  ), false);
$$;

revoke all on function public.exam_can_mark_attempt(uuid) from public, anon;
grant execute on function public.exam_can_mark_attempt(uuid) to authenticated;

-- Marks an attempt from its stored answers and the current correct answers. Objective questions (choice, true/false,
-- fill in the blank) are marked again; written answers keep the marks a teacher gave. Total = all active questions.
-- Internal: callers check permission.
create or replace function public.exam_mark_attempt(p_attempt uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_test uuid;
  v_max numeric(10,2);
  v_obt numeric(10,2);
  v_manual boolean;
  v_unmarked boolean;
begin
  select s.test_id into v_test
  from public.exam_attempts a join public.exam_test_sessions s on s.id = a.session_id
  where a.id = p_attempt;
  if v_test is null then
    return;
  end if;

  with scored as (
    select q.id as question_id, q.marks,
      case
        when q.question_type in ('mcq_single', 'true_false') then
          coalesce(btrim(ans.answer->>'value'), '') <> ''
          and lower(btrim(ans.answer->>'value')) = lower(btrim(coalesce(sol.correct_answer->>'value', '')))
        when q.question_type = 'fill_blank' then
          coalesce(btrim(ans.answer->>'value'), '') <> ''
          and regexp_replace(lower(btrim(ans.answer->>'value')), '\s+', ' ', 'g')
            = regexp_replace(lower(btrim(coalesce(sol.correct_answer->>'value', ''))), '\s+', ' ', 'g')
        else null
      end as is_correct
    from public.exam_questions q
    left join public.exam_question_solutions sol on sol.question_id = q.id
    left join public.exam_attempt_answers ans on ans.question_id = q.id and ans.attempt_id = p_attempt
    where q.test_id = v_test and q.active
  )
  update public.exam_attempt_answers a
  set is_correct = s.is_correct,
      awarded_marks = case when s.is_correct then s.marks else 0 end,
      marked_at = now()
  from scored s
  where a.attempt_id = p_attempt and a.question_id = s.question_id and s.is_correct is not null;

  select coalesce(sum(q.marks), 0),
         coalesce(sum(case
           when q.question_type in ('mcq_single', 'true_false', 'fill_blank') then case when a.is_correct then q.marks else 0 end
           else least(greatest(coalesce(a.awarded_marks, 0), 0), q.marks)
         end), 0),
         coalesce(bool_or(q.question_type not in ('mcq_single', 'true_false', 'fill_blank')), false),
         coalesce(bool_or(q.question_type not in ('mcq_single', 'true_false', 'fill_blank') and a.id is not null and a.marked_at is null), false)
  into v_max, v_obt, v_manual, v_unmarked
  from public.exam_questions q
  left join public.exam_attempt_answers a on a.question_id = q.id and a.attempt_id = p_attempt
  where q.test_id = v_test and q.active;

  update public.exam_attempts
  set max_marks = v_max,
      obtained_marks = v_obt,
      percent = case when v_max > 0 then (v_obt / v_max) * 100 else 0 end,
      graded_at = case when not v_unmarked then now() else graded_at end,
      status = case when submitted_at is null then status when not v_unmarked then 'graded' else 'submitted' end
  where id = p_attempt;
end;
$$;

revoke all on function public.exam_mark_attempt(uuid) from public, anon, authenticated;

-- The learner's own Submit (and time running out). Doesn't mark again when already handed in.
create or replace function public.submit_exam_attempt(attempt_uuid uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_requires boolean;
  v_status text;
begin
  if v_student is null then
    raise exception 'Not a student user';
  end if;
  select * into a from public.exam_attempts x where x.id = attempt_uuid and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;
  if a.set_aside_at is not null then
    raise exception 'The school set this attempt aside. Open the exam again to start a new one.';
  end if;
  if a.submitted_at is not null then
    return;
  end if;
  if a.locked_at is not null then
    raise exception 'Your exam is locked. Ask the exam supervisor to unlock it, then submit.';
  end if;
  if not public.can_student_access_session(a.session_id) then
    raise exception 'Session not accessible';
  end if;
  select s.requires_secret_code into v_requires from public.exam_test_sessions s where s.id = a.session_id;
  if coalesce(v_requires, false) and not coalesce(a.secret_code_verified, false) then
    raise exception 'Secret code not verified';
  end if;

  perform public.exam_stop_clock(a.id);
  update public.exam_attempts set submitted_at = now(), status = 'submitted', away_since = null where id = a.id;
  perform public.exam_mark_attempt(a.id);

  select x.status into v_status from public.exam_attempts x where x.id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'submit', jsonb_build_object('auto_graded', v_status = 'graded'));
end;
$$;

revoke all on function public.submit_exam_attempt(uuid) from public, anon;
grant execute on function public.submit_exam_attempt(uuid) to authenticated;

-- The school hands an attempt in (end of exam, session closed, set aside). Internal.
create or replace function public.exam_finalise_attempt(p_attempt uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.exam_attempts where id = p_attempt and submitted_at is null) then
    return;
  end if;
  -- A learner who went quiet (closed the browser, power cut) used time only up to their last check-in. Before
  -- 30 Nov 2026 the clock ran on until the school handed them in (once 39 hours for a 20-minute paper), which left
  -- nothing for "Let back in".
  perform public.exam_stop_clock(p_attempt, (
    select case when x.last_seen_at is not null and now() - x.last_seen_at > interval '45 seconds' then x.last_seen_at end
    from public.exam_attempts x where x.id = p_attempt));
  update public.exam_attempts
  set submitted_at = now(), status = 'submitted', locked_at = null, away_since = null
  where id = p_attempt;
  perform public.exam_mark_attempt(p_attempt);
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (p_attempt, 'handed_in_by_school', jsonb_build_object('reason', p_reason, 'by', auth.uid()));
end;
$$;

revoke all on function public.exam_finalise_attempt(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Starting, checking in, reopening and unlocking (set-aside attempts and lock settings)
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.start_exam_attempt(session_uuid uuid, secret_code_input text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student_id uuid;
  v_attempt_id uuid;
  v_requires boolean;
  v_secret text;
begin
  v_student_id := public.current_student_id();
  if v_student_id is null then
    raise exception 'Not a student user';
  end if;

  if not public.can_student_access_session(session_uuid) then
    raise exception 'Session not accessible';
  end if;

  select s.requires_secret_code, s.secret_code
  into v_requires, v_secret
  from public.exam_test_sessions s
  where s.id = session_uuid;

  if coalesce(v_requires, false) = true then
    if secret_code_input is null or length(btrim(secret_code_input)) = 0 then
      raise exception 'Secret code required';
    end if;
    if btrim(secret_code_input) <> coalesce(v_secret, '') then
      raise exception 'Invalid secret code';
    end if;
  end if;

  -- The current attempt; one the school set aside doesn't count, so the learner starts again.
  select a.id into v_attempt_id
  from public.exam_attempts a
  where a.session_id = session_uuid
    and a.student_id = v_student_id
    and a.set_aside_at is null;

  if v_attempt_id is null then
    insert into public.exam_attempts (session_id, student_id, secret_code_verified)
    values (session_uuid, v_student_id, coalesce(v_requires, false) = false or btrim(secret_code_input) = coalesce(v_secret, ''))
    returning id into v_attempt_id;
  else
    update public.exam_attempts
      set secret_code_verified = true
    where id = v_attempt_id
      and coalesce(v_requires, false) = true
      and btrim(secret_code_input) = coalesce(v_secret, '');
  end if;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (v_attempt_id, 'start', jsonb_build_object('secret_code_required', coalesce(v_requires, false)));

  return v_attempt_id;
end;
$$;

revoke all on function public.start_exam_attempt(uuid, text) from public, anon;
grant execute on function public.start_exam_attempt(uuid, text) to authenticated;

-- A new attempt keeps a copy of the lock settings it started under.
create or replace function public.exam_attempts_copy_lock_settings()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  select jsonb_build_object('away_seconds', s.lock_away_seconds, 'lock_on_cutoff', s.lock_on_cutoff)
  into new.lock_settings
  from public.exam_test_sessions s
  where s.id = new.session_id;
  return new;
end;
$$;

drop trigger if exists exam_attempts_copy_lock_settings on public.exam_attempts;
create trigger exam_attempts_copy_lock_settings
  before insert on public.exam_attempts
  for each row execute function public.exam_attempts_copy_lock_settings();

-- The learner's page checks in (see 20261124). Now follows the session's lock settings.
create or replace function public.exam_checkin(p_attempt uuid, p_event text, p_hidden_seconds int default null)
returns table (status text, seconds_left int, locked boolean, submitted boolean, locked_reason text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_limit int;
  v_cutoff_lock boolean;
  v_away int;
  v_gap int;
  v_left int;
begin
  if v_student is null then
    raise exception 'Not a learner user';
  end if;
  if p_event is null or p_event not in ('load', 'heartbeat', 'away', 'back') then
    raise exception 'Unknown check-in';
  end if;
  select * into a from public.exam_attempts x where x.id = p_attempt and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;
  select s.lock_away_seconds, coalesce(s.lock_on_cutoff, true) into v_limit, v_cutoff_lock
  from public.exam_test_sessions s where s.id = a.session_id;

  if a.submitted_at is null and a.locked_at is null and a.set_aside_at is null
     and public.can_student_access_session(a.session_id) then
    if p_event = 'away' then
      -- With the away lock off, leaving is recorded but the clock keeps running (decided 30 Nov 2026).
      if v_limit is not null then
        perform public.exam_stop_clock(a.id);
      end if;
      update public.exam_attempts x set away_since = coalesce(x.away_since, now()), last_seen_at = now() where x.id = a.id;
      insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
      values (a.id, 'left_page', jsonb_build_object('lock_after_seconds', v_limit));

    elsif a.clock_started_at is not null and a.away_since is null and a.last_seen_at is not null
          and now() - a.last_seen_at > interval '45 seconds' then
      -- The page was cut off (power, network, browser closed). Count time only up to the last check-in.
      v_gap := floor(extract(epoch from (now() - a.last_seen_at)))::int;
      perform public.exam_stop_clock(a.id, a.last_seen_at);
      if v_cutoff_lock then
        perform public.exam_lock_internal(a.id, 'interrupted', jsonb_build_object('seconds_away', v_gap));
      else
        insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
        values (a.id, 'interrupted', jsonb_build_object('seconds_away', v_gap, 'lock_on_cutoff', false));
        update public.exam_attempts x
        set clock_started_at = now(), last_seen_at = now(),
            status = case when x.status = 'locked' then 'in_progress' else x.status end
        where x.id = a.id;
      end if;

    else
      v_away := greatest(
        coalesce(floor(extract(epoch from (now() - a.away_since)))::int, 0),
        case when p_event = 'back' then least(greatest(coalesce(p_hidden_seconds, 0), 0), 86400) else 0 end
      );
      if v_limit is not null and v_away >= v_limit then
        perform public.exam_lock_internal(a.id, 'left_page', jsonb_build_object('seconds_away', v_away, 'lock_after_seconds', v_limit));
      else
        if a.away_since is not null then
          insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
          values (a.id, 'back', jsonb_build_object('seconds_away', v_away, 'lock_after_seconds', v_limit));
        end if;
        update public.exam_attempts x
        set away_since = null,
            clock_started_at = coalesce(x.clock_started_at, now()),
            last_seen_at = now(),
            status = case when x.status = 'locked' then 'in_progress' else x.status end
        where x.id = a.id;
      end if;
    end if;

    -- Time up: hand in with the answers saved.
    select * into a from public.exam_attempts x where x.id = p_attempt;
    if a.submitted_at is null and a.locked_at is null and a.clock_started_at is not null then
      v_left := public.exam_seconds_left(a.id);
      if v_left is not null and v_left <= 0 then
        perform public.exam_stop_clock(a.id);
        insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
        values (a.id, 'time_up', '{}'::jsonb);
        perform public.submit_exam_attempt(a.id);
      end if;
    end if;
  end if;

  select * into a from public.exam_attempts x where x.id = p_attempt;
  status := a.status;
  seconds_left := greatest(public.exam_seconds_left(a.id), 0);
  locked := a.locked_at is not null;
  submitted := a.submitted_at is not null or a.set_aside_at is not null;
  locked_reason := a.locked_reason;
  return next;
end;
$$;

revoke all on function public.exam_checkin(uuid, text, int) from public, anon;
grant execute on function public.exam_checkin(uuid, text, int) to authenticated;

-- Conductors' "Let back in" (school hand-ins only, see 20261124b). Not for set-aside attempts.
create or replace function public.exam_reopen_attempt(p_attempt uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  s public.exam_test_sessions%rowtype;
  v_by_school boolean;
begin
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That learner''s exam was not found.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(a.session_id), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if a.set_aside_at is not null then
    raise exception 'This attempt was set aside, so it can''t be reopened.';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Say why the learner is being let back in.';
  end if;
  if a.submitted_at is null then
    raise exception 'This learner hasn''t been handed in.';
  end if;
  select (e.event_type = 'handed_in_by_school') into v_by_school
  from public.exam_malpractice_events e
  where e.attempt_id = a.id and e.event_type in ('handed_in_by_school', 'submit', 'time_up', 'reopened')
  order by e.created_at desc limit 1;
  if not coalesce(v_by_school, false) then
    raise exception 'This learner handed in their own answers (or their time ran out), so it can''t be reopened.';
  end if;
  select * into s from public.exam_test_sessions where id = a.session_id;
  if s.results_released_at is not null then
    raise exception 'Results for this session have been released, so it can''t be reopened.';
  end if;
  if not (s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now()) and (s.starts_at is null or s.starts_at <= now())) then
    raise exception 'The session is closed to learners. Move its end date first, then let the learner back in.';
  end if;

  update public.exam_attempts
  set submitted_at = null, graded_at = null, status = 'in_progress',
      locked_at = null, locked_reason = null, clock_started_at = null, last_seen_at = null, away_since = null
  where id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'reopened', jsonb_build_object('reason', btrim(p_reason), 'by', auth.uid()));
end;
$$;

revoke all on function public.exam_reopen_attempt(uuid, text) from public, anon;
grant execute on function public.exam_reopen_attempt(uuid, text) to authenticated;

create or replace function public.exam_unlock_attempts(
  p_session uuid,
  p_attempt uuid default null,
  p_note text default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_ids uuid[];
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  if not (coalesce(public.is_staff(), false) or coalesce(public.can_conduct_session(p_session), false)) then
    raise exception 'You are not assigned to conduct this session.';
  end if;
  if p_reason is not null and p_reason not in ('power_cut', 'network', 'device', 'left_page', 'rescheduled', 'other') then
    raise exception 'Choose why the exam is being unlocked.';
  end if;
  if p_reason = 'other' and v_note is null then
    raise exception 'Say why the exam is being unlocked.';
  end if;
  if p_reason is null and v_note is null then
    raise exception 'Choose why the exam is being unlocked.';
  end if;

  -- The clock starts again when the learner's page next checks in.
  with done as (
    update public.exam_attempts a
    set locked_at = null,
        locked_reason = null,
        status = case when a.status = 'locked' and a.submitted_at is null then 'in_progress' else a.status end,
        clock_started_at = null,
        away_since = null,
        last_seen_at = null,
        unlocked_at = now(),
        unlocked_by = auth.uid(),
        unlock_note = v_note,
        unlock_reason = p_reason
    where a.session_id = p_session
      and a.locked_at is not null
      and a.set_aside_at is null
      and (p_attempt is null or a.id = p_attempt)
    returning a.id
  )
  select coalesce(array_agg(id), '{}') into v_ids from done;

  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, case when p_attempt is null then 'bulk_unlock' else 'unlock' end,
         jsonb_build_object('unlock_reason', p_reason, 'unlock_note', v_note, 'unlocked_by', auth.uid())
  from unnest(v_ids) as x;

  return coalesce(array_length(v_ids, 1), 0);
end;
$$;

revoke all on function public.exam_unlock_attempts(uuid, uuid, text, text) from public, anon;
grant execute on function public.exam_unlock_attempts(uuid, uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Answers: saved in batches from the learner's device
-- ---------------------------------------------------------------------------------------------------------------

-- p_answers: [{"question_id": uuid, "answer": {"value": "..."}, "rev": 1732950000123}, ...] (at most 500).
-- Returns {"state": "ok" | "locked" | "submitted" | "closed" | "time_up", "saved": {question_id: rev, ...},
-- "rejected": [question_id, ...]}. "saved" lists the version the school now holds for each question sent, so the
-- device can tell which answers have arrived. Answers are refused (and stay on the device) while the exam is locked,
-- handed in, closed or more than a minute past its time.
create or replace function public.exam_save_answers(p_attempt uuid, p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student uuid := public.current_student_id();
  a public.exam_attempts%rowtype;
  v_test uuid;
  v_requires boolean;
  v_left int;
  v_saved jsonb;
  v_rejected jsonb;
begin
  if v_student is null then
    raise exception 'Not a learner user';
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    raise exception 'Answers must be a list.';
  end if;
  if jsonb_array_length(p_answers) > 500 then
    raise exception 'Send at most 500 answers at a time.';
  end if;

  select * into a from public.exam_attempts x where x.id = p_attempt and x.student_id = v_student for update;
  if a.id is null then
    raise exception 'Attempt not found';
  end if;
  select s.test_id, s.requires_secret_code into v_test, v_requires from public.exam_test_sessions s where s.id = a.session_id;

  if a.submitted_at is not null or a.set_aside_at is not null then
    return jsonb_build_object('state', 'submitted', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;
  if a.locked_at is not null then
    return jsonb_build_object('state', 'locked', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;
  if not public.can_student_access_session(a.session_id)
     or (coalesce(v_requires, false) and not coalesce(a.secret_code_verified, false)) then
    return jsonb_build_object('state', 'closed', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;
  v_left := public.exam_seconds_left(a.id);
  if v_left is not null and v_left < -60 then
    return jsonb_build_object('state', 'time_up', 'saved', '{}'::jsonb, 'rejected', '[]'::jsonb);
  end if;

  -- Parse, keep the newest version per question, and only questions on this paper.
  with raw as (
    select
      case when (e->>'question_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           then (e->>'question_id')::uuid end as question_id,
      e->>'question_id' as raw_id,
      e->'answer' as answer,
      case when (e->>'rev') ~ '^[0-9]{1,18}$' then (e->>'rev')::bigint else 0 end as rev
    from jsonb_array_elements(p_answers) e
  ), valid as (
    select distinct on (r.question_id) r.question_id, r.rev,
      case
        when r.answer is null or jsonb_typeof(r.answer) = 'null' then null
        else jsonb_build_object('value', left(coalesce(r.answer->>'value', ''), 20000))
      end as answer
    from raw r
    join public.exam_questions q on q.id = r.question_id and q.test_id = v_test and q.active
    order by r.question_id, r.rev desc
  ), up as (
    insert into public.exam_attempt_answers as t (attempt_id, question_id, answer, client_rev, saved_at)
    select p_attempt, v.question_id, v.answer, v.rev, now() from valid v
    on conflict (attempt_id, question_id) do update
      set answer = excluded.answer, client_rev = excluded.client_rev, saved_at = excluded.saved_at
      where t.client_rev is null or excluded.client_rev > t.client_rev
    returning t.question_id
  )
  select
    coalesce((select jsonb_object_agg(v.question_id::text, greatest(v.rev, coalesce(t.client_rev, 0)))
              from valid v
              left join public.exam_attempt_answers t on t.attempt_id = p_attempt and t.question_id = v.question_id), '{}'::jsonb),
    coalesce((select jsonb_agg(distinct r.raw_id) from raw r
              where r.question_id is null
                 or not exists (select 1 from public.exam_questions q where q.id = r.question_id and q.test_id = v_test and q.active)), '[]'::jsonb)
  into v_saved, v_rejected
  from (select count(*) from up) done;

  return jsonb_build_object('state', 'ok', 'saved', v_saved, 'rejected', v_rejected);
end;
$$;

revoke all on function public.exam_save_answers(uuid, jsonb) from public, anon;
grant execute on function public.exam_save_answers(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 7. Moving an exam
-- ---------------------------------------------------------------------------------------------------------------

-- Admins and the paper's teacher. Returns how many learners were paused. p_starts_at/p_ends_at are the new times.
create or replace function public.exam_move_session(
  p_session uuid,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_reason text,
  p_note text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_closed_now boolean;
  r record;
  n int := 0;
begin
  if auth.uid() is null then
    raise exception 'Please sign in again.';
  end if;
  select * into s from public.exam_test_sessions where id = p_session for update;
  if s.id is null then
    raise exception 'That exam session was not found.';
  end if;
  if not coalesce(public.can_schedule_test(s.test_id, s.class_id), false) then
    raise exception 'Only admins and the teacher who set this paper can move this exam.';
  end if;
  if public.exam_move_reason_label(p_reason) is null then
    raise exception 'Choose why the exam is being moved.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the exam is being moved.';
  end if;
  if p_starts_at is null or p_ends_at is null then
    raise exception 'Choose the new start and end.';
  end if;
  if p_ends_at <= p_starts_at then
    raise exception 'The end must be after the start.';
  end if;
  if p_ends_at <= now() then
    raise exception 'The new end has already passed. Choose a later time.';
  end if;
  if s.starts_at is not distinct from p_starts_at and s.ends_at is not distinct from p_ends_at then
    raise exception 'The exam already has these times.';
  end if;

  -- Learners writing now are paused if the new times close the session now; they carry on when it reopens.
  v_closed_now := p_starts_at > now();
  if v_closed_now then
    for r in
      select a.id from public.exam_attempts a
      where a.session_id = p_session and a.submitted_at is null and a.locked_at is null and a.set_aside_at is null
    loop
      perform public.exam_lock_internal(r.id, 'rescheduled',
        jsonb_build_object('moved_by', auth.uid(), 'new_start', p_starts_at, 'new_end', p_ends_at));
      n := n + 1;
    end loop;
  end if;

  perform set_config('app.exam_move', 'on', true);
  perform set_config('app.exam_move_reason', p_reason, true);
  perform set_config('app.exam_move_note', coalesce(v_note, ''), true);
  perform set_config('app.exam_move_paused', n::text, true);
  update public.exam_test_sessions set starts_at = p_starts_at, ends_at = p_ends_at where id = p_session;
  perform set_config('app.exam_move', '', true);
  perform set_config('app.exam_move_reason', '', true);
  perform set_config('app.exam_move_note', '', true);
  perform set_config('app.exam_move_paused', '', true);
  return n;
end;
$$;

revoke all on function public.exam_move_session(uuid, timestamptz, timestamptz, text, text) from public, anon;
grant execute on function public.exam_move_session(uuid, timestamptz, timestamptz, text, text) to authenticated;

-- Whether anyone has started a session (current or set-aside attempts). For the session guard.
create or replace function public.exam_session_has_attempts(p_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.exam_attempts a where a.session_id = p_session);
$$;

revoke all on function public.exam_session_has_attempts(uuid) from public, anon;
grant execute on function public.exam_session_has_attempts(uuid) to authenticated;

-- Direct changes to sessions (the session form): lock settings only through exam_set_lock_settings (admins), and
-- once anyone has started, the dates only through exam_move_session and the paper never.
-- The guard functions in this file are NOT security definer on purpose: they run as whoever made the change, so
-- current_user is 'authenticated' for a change from the website and the function owner for the school's own
-- (security definer) functions, which pass.
create or replace function public.exam_sessions_guard_changes()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if current_user not in ('authenticated', 'anon') then
    return new; -- the school's own functions
  end if;
  if tg_op = 'INSERT' then
    if not coalesce(public.is_admin(), false) then
      new.lock_away_seconds := 10;
      new.lock_on_cutoff := true;
    end if;
    return new;
  end if;
  if new.lock_away_seconds is distinct from old.lock_away_seconds or new.lock_on_cutoff is distinct from old.lock_on_cutoff then
    raise exception 'Lock settings are changed with "Lock settings" on the session page (admins only).';
  end if;
  if public.exam_session_has_attempts(old.id) then
    if new.starts_at is distinct from old.starts_at or new.ends_at is distinct from old.ends_at then
      raise exception 'Learners have started this exam, so use "Move this exam" to change its date and time, with a reason.';
    end if;
    if new.test_id is distinct from old.test_id then
      raise exception 'Learners have sat this paper in this session, so the paper can''t be changed. Create a new session for the other paper.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists exam_sessions_guard_changes on public.exam_test_sessions;
create trigger exam_sessions_guard_changes
  before insert or update on public.exam_test_sessions
  for each row execute function public.exam_sessions_guard_changes();

-- Every change of date or time is logged (from the form or a move), and the class is told when learners can see it.
create or replace function public.exam_sessions_log_dates()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_test text;
  v_body text;
  v_paused int := nullif(current_setting('app.exam_move_paused', true), '')::int;
begin
  if new.starts_at is not distinct from old.starts_at and new.ends_at is not distinct from old.ends_at then
    return null;
  end if;
  insert into public.exam_session_events (session_id, action, detail, reason, note, done_by, done_by_name)
  values (
    new.id, 'moved',
    jsonb_build_object(
      'from', jsonb_build_object('starts_at', old.starts_at, 'ends_at', old.ends_at),
      'to', jsonb_build_object('starts_at', new.starts_at, 'ends_at', new.ends_at),
      'paused', v_paused,
      'via', case when coalesce(current_setting('app.exam_move', true), '') = 'on' then 'move' else 'session_settings' end
    ),
    nullif(current_setting('app.exam_move_reason', true), ''),
    nullif(current_setting('app.exam_move_note', true), ''),
    auth.uid(),
    public.exam_actor_name()
  )
  returning id into v_id;

  if new.active and new.status = 'active' and new.class_id is not null and public.exam_test_approved(new.test_id)
     and (new.ends_at is null or new.ends_at > now()) then
    begin
      select name into v_test from public.exam_tests where id = new.test_id;
      v_body := case
        when new.starts_at is not null and new.starts_at > now() then 'It now opens ' || public.notify_when(new.starts_at) || '.'
        else 'It is open now.'
      end || case when new.ends_at is not null then ' It closes ' || public.notify_when(new.ends_at) || '.' else '' end;
      perform public.notify_class(new.class_id, 'exam_moved', 'Exam moved: ' || coalesce(v_test, 'exam'), v_body, '/portal/exams', v_id);
    exception when others then
      raise warning 'exam_moved notification failed: %', sqlerrm;
    end;
  end if;
  return null;
end;
$$;

drop trigger if exists exam_sessions_log_dates on public.exam_test_sessions;
create trigger exam_sessions_log_dates
  after update of starts_at, ends_at on public.exam_test_sessions
  for each row execute function public.exam_sessions_log_dates();

-- ---------------------------------------------------------------------------------------------------------------
-- 8. Lock settings (admins)
-- ---------------------------------------------------------------------------------------------------------------

-- p_away_seconds: 5–600, or null = never lock for leaving the page. Returns how many open attempts it applies to.
create or replace function public.exam_set_lock_settings(
  p_session uuid,
  p_away_seconds int,
  p_lock_on_cutoff boolean,
  p_reason text,
  p_note text default null
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_from jsonb;
  v_to jsonb;
  v_ids uuid[];
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can change an exam''s lock settings.';
  end if;
  select * into s from public.exam_test_sessions where id = p_session for update;
  if s.id is null then
    raise exception 'That exam session was not found.';
  end if;
  if p_away_seconds is not null and p_away_seconds not between 5 and 600 then
    raise exception 'Choose between 5 seconds and 10 minutes, or Off.';
  end if;
  if p_lock_on_cutoff is null then
    raise exception 'Choose whether a cut-off locks the exam.';
  end if;
  if public.exam_lock_change_reason_label(p_reason) is null then
    raise exception 'Choose why the lock settings are changing.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the lock settings are changing.';
  end if;
  if s.lock_away_seconds is not distinct from p_away_seconds and s.lock_on_cutoff is not distinct from p_lock_on_cutoff then
    raise exception 'These are already the lock settings.';
  end if;

  v_from := jsonb_build_object('away_seconds', s.lock_away_seconds, 'lock_on_cutoff', s.lock_on_cutoff);
  v_to := jsonb_build_object('away_seconds', p_away_seconds, 'lock_on_cutoff', p_lock_on_cutoff);
  update public.exam_test_sessions set lock_away_seconds = p_away_seconds, lock_on_cutoff = p_lock_on_cutoff where id = p_session;

  select coalesce(array_agg(a.id), '{}') into v_ids
  from public.exam_attempts a
  where a.session_id = p_session and a.submitted_at is null and a.set_aside_at is null;

  insert into public.exam_session_events (session_id, action, detail, reason, note, done_by, done_by_name)
  values (p_session, 'lock_settings', jsonb_build_object('from', v_from, 'to', v_to, 'open_attempts', cardinality(v_ids)),
          p_reason, v_note, auth.uid(), public.exam_actor_name());

  -- Each learner writing now has the change in their own record.
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  select x, 'lock_settings_changed',
         jsonb_build_object('from', v_from, 'to', v_to, 'reason', p_reason, 'by', auth.uid(), 'by_name', public.exam_actor_name())
  from unnest(v_ids) x;

  return cardinality(v_ids);
end;
$$;

revoke all on function public.exam_set_lock_settings(uuid, int, boolean, text, text) from public, anon;
grant execute on function public.exam_set_lock_settings(uuid, int, boolean, text, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 9. Set aside, let back in, re-mark
-- ---------------------------------------------------------------------------------------------------------------

-- Admins. The attempt is handed in (if still open) and marked, then kept on record with the reason and the admin's
-- name, and hidden from every list. The learner can start again while the session is open.
create or replace function public.exam_set_aside_attempt(p_attempt uuid, p_reason text, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can set an attempt aside.';
  end if;
  if public.exam_set_aside_reason_label(p_reason) is null then
    raise exception 'Choose why the attempt is being set aside.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the attempt is being set aside.';
  end if;
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That attempt was not found.';
  end if;
  if a.set_aside_at is not null then
    raise exception 'This attempt is already set aside.';
  end if;

  perform public.exam_finalise_attempt(a.id, 'set_aside');
  select * into a from public.exam_attempts where id = p_attempt;
  update public.exam_attempts
  set set_aside_at = now(), set_aside_by = auth.uid(), set_aside_by_name = public.exam_actor_name(),
      set_aside_reason = p_reason, set_aside_note = v_note
  where id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'set_aside', jsonb_build_object(
    'reason', p_reason, 'reason_label', public.exam_set_aside_reason_label(p_reason), 'note', v_note,
    'by', auth.uid(), 'by_name', public.exam_actor_name(),
    'obtained_marks', a.obtained_marks, 'max_marks', a.max_marks));
end;
$$;

revoke all on function public.exam_set_aside_attempt(uuid, text, text) from public, anon;
grant execute on function public.exam_set_aside_attempt(uuid, text, text) to authenticated;

-- Admins: a learner who handed in (themselves, by time, or by the school) continues their own attempt with the
-- answers the school holds, plus p_minutes extra (0–120; needed when no time is left). Session must be open now and
-- results not released.
create or replace function public.exam_let_back_in(p_attempt uuid, p_reason text, p_note text default null, p_minutes int default 0)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.exam_attempts%rowtype;
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_left int;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can let a learner back in after they handed in.';
  end if;
  if public.exam_set_aside_reason_label(p_reason) is null then
    raise exception 'Choose why the learner is being let back in.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the learner is being let back in.';
  end if;
  if coalesce(p_minutes, 0) not between 0 and 120 then
    raise exception 'Give between 0 and 120 extra minutes.';
  end if;
  select * into a from public.exam_attempts where id = p_attempt for update;
  if a.id is null then
    raise exception 'That attempt was not found.';
  end if;
  if a.set_aside_at is not null then
    raise exception 'This attempt was set aside, so it can''t be reopened.';
  end if;
  if a.submitted_at is null then
    raise exception 'This learner hasn''t handed in yet. Unlock them or add time in the exam room instead.';
  end if;
  select * into s from public.exam_test_sessions where id = a.session_id;
  if s.results_released_at is not null then
    raise exception 'Results for this session have been released. Unrelease them first, then let the learner back in.';
  end if;
  if not (s.active and s.status = 'active' and (s.ends_at is null or s.ends_at >= now()) and (s.starts_at is null or s.starts_at <= now())) then
    raise exception 'The session is closed to learners. Move the exam to a time that includes now, then let the learner back in.';
  end if;
  -- Time left now. With none left (time ran out, or an older hand-in counted time after the learner went quiet),
  -- the extra minutes are all they get: their used time is set to the limit first, and the old figure is logged.
  v_left := public.exam_seconds_left(a.id);
  if v_left is not null and v_left <= 0 and coalesce(p_minutes, 0) = 0 then
    raise exception 'This learner has no time left. Give them some extra minutes.';
  end if;
  if a.extra_seconds + coalesce(p_minutes, 0) * 60 > 7200 then
    raise exception 'A learner can have at most 2 hours of extra time in all.';
  end if;

  update public.exam_attempts x
  set submitted_at = null, graded_at = null, status = 'in_progress',
      locked_at = null, locked_reason = null, clock_started_at = null, last_seen_at = null, away_since = null,
      used_seconds = case when v_left is not null and v_left < 0 then x.used_seconds + v_left else x.used_seconds end,
      extra_seconds = x.extra_seconds + coalesce(p_minutes, 0) * 60
  where x.id = a.id;
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (a.id, 'reopened', jsonb_build_object(
    'reason', p_reason, 'reason_label', public.exam_set_aside_reason_label(p_reason), 'note', v_note,
    'minutes', coalesce(p_minutes, 0), 'by', auth.uid(), 'by_name', public.exam_actor_name(), 'by_admin', true,
    'seconds_left_before', v_left, 'used_seconds_before', a.used_seconds,
    'obtained_marks', a.obtained_marks, 'max_marks', a.max_marks));
end;
$$;

revoke all on function public.exam_let_back_in(uuid, text, text, int) from public, anon;
grant execute on function public.exam_let_back_in(uuid, text, text, int) to authenticated;

-- Admins and the paper's teacher: mark handed-in attempts again from their stored answers. p_attempts null = every
-- handed-in attempt in the session. Once results are released, admins only. Returns before and after per attempt.
create or replace function public.exam_remark_attempts(p_session uuid, p_attempts uuid[], p_reason text, p_note text default null)
returns table (attempt_id uuid, old_obtained numeric, new_obtained numeric, old_max numeric, new_max numeric)
language plpgsql
security definer
set search_path = public
as $$
declare
  s public.exam_test_sessions%rowtype;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  r record;
  v_new record;
begin
  select * into s from public.exam_test_sessions where id = p_session;
  if s.id is null then
    raise exception 'That exam session was not found.';
  end if;
  if not coalesce(public.can_manage_test(s.test_id), false) then
    raise exception 'Only admins and the teacher who set this paper can re-mark it.';
  end if;
  if s.results_released_at is not null and not coalesce(public.is_admin(), false) then
    raise exception 'Results for this session have been released, so only an admin can re-mark it.';
  end if;
  if public.exam_remark_reason_label(p_reason) is null then
    raise exception 'Choose why the answers are being marked again.';
  end if;
  if p_reason = 'other' and length(coalesce(v_note, '')) < 5 then
    raise exception 'Say why the answers are being marked again.';
  end if;
  if p_attempts is not null and cardinality(p_attempts) = 0 then
    raise exception 'Choose the learners to re-mark, or everyone.';
  end if;

  for r in
    select a.id, a.obtained_marks, a.max_marks
    from public.exam_attempts a
    where a.session_id = p_session and a.submitted_at is not null and a.set_aside_at is null
      and (p_attempts is null or a.id = any(p_attempts))
    order by a.id
    for update
  loop
    perform public.exam_mark_attempt(r.id);
    select x.obtained_marks, x.max_marks into v_new from public.exam_attempts x where x.id = r.id;
    insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
    values (r.id, 'remarked', jsonb_build_object(
      'reason', p_reason, 'reason_label', public.exam_remark_reason_label(p_reason), 'note', v_note,
      'by', auth.uid(), 'by_name', public.exam_actor_name(),
      'from', jsonb_build_object('obtained_marks', r.obtained_marks, 'max_marks', r.max_marks),
      'to', jsonb_build_object('obtained_marks', v_new.obtained_marks, 'max_marks', v_new.max_marks)));
    attempt_id := r.id;
    old_obtained := r.obtained_marks;
    new_obtained := v_new.obtained_marks;
    old_max := r.max_marks;
    new_max := v_new.max_marks;
    return next;
  end loop;
end;
$$;

revoke all on function public.exam_remark_attempts(uuid, uuid[], text, text) from public, anon;
grant execute on function public.exam_remark_attempts(uuid, uuid[], text, text) to authenticated;

-- What each attempt saved, for "Check for lost answers" (admins and the paper's teacher).
create or replace function public.exam_attempt_health(p_session uuid)
returns table (
  attempt_id uuid,
  questions int,
  answered int,
  on_other_paper int,
  last_answer_at timestamptz,
  last_seen_at timestamptz,
  submitted_at timestamptz,
  used_seconds int,
  duration_minutes int,
  cut_offs int,
  away_locks int,
  handed_in_how text,
  looks_short boolean
)
language sql
stable
security definer
set search_path = public
as $$
  with s as (
    select s.id, s.test_id, t.duration_minutes
    from public.exam_test_sessions s join public.exam_tests t on t.id = s.test_id
    where s.id = p_session and coalesce(public.can_manage_test(s.test_id), false)
  ), q as (
    select count(*)::int as n from public.exam_questions where test_id = (select test_id from s) and active
  )
  select a.id, q.n, coalesce(ans.answered, 0), coalesce(ans.other, 0), ans.last_at, a.last_seen_at, a.submitted_at,
         a.used_seconds, s.duration_minutes, coalesce(ev.cut_offs, 0), coalesce(ev.away_locks, 0), ev.how,
         (a.submitted_at is not null and q.n > 0 and coalesce(ans.answered, 0) * 2 < q.n)
  from s
  cross join q
  join public.exam_attempts a on a.session_id = s.id and a.set_aside_at is null
  left join lateral (
    select count(*) filter (where qq.test_id = s.test_id and qq.active and coalesce(btrim(x.answer->>'value'), '') <> '')::int as answered,
           count(*) filter (where qq.test_id is distinct from s.test_id)::int as other,
           max(coalesce(x.saved_at, x.created_at)) as last_at
    from public.exam_attempt_answers x
    left join public.exam_questions qq on qq.id = x.question_id
    where x.attempt_id = a.id
  ) ans on true
  left join lateral (
    select count(*) filter (where (e.event_type = 'lock' and e.event_data->>'reason' = 'interrupted') or e.event_type = 'interrupted')::int as cut_offs,
           count(*) filter (where e.event_type = 'lock' and e.event_data->>'reason' = 'left_page')::int as away_locks,
           (array_agg(e.event_type order by e.created_at desc)
              filter (where e.event_type in ('submit', 'time_up', 'handed_in_by_school', 'reopened')))[1] as how
    from public.exam_malpractice_events e
    where e.attempt_id = a.id
  ) ev on true;
$$;

revoke all on function public.exam_attempt_health(uuid) from public, anon;
grant execute on function public.exam_attempt_health(uuid) to authenticated;

-- Attempts set aside in a session, with names (staff, and the room's conductors).
create or replace function public.exam_set_aside_list(p_session uuid)
returns table (
  attempt_id uuid,
  first_name text,
  last_name text,
  admission_number text,
  obtained_marks numeric,
  max_marks numeric,
  started_at timestamptz,
  submitted_at timestamptz,
  set_aside_at timestamptz,
  set_aside_by_name text,
  set_aside_reason text,
  set_aside_note text
)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, st.first_name, st.last_name, st.admission_number, a.obtained_marks, a.max_marks, a.started_at,
         a.submitted_at, a.set_aside_at, a.set_aside_by_name, a.set_aside_reason, a.set_aside_note
  from public.exam_attempts a
  join public.students st on st.id = a.student_id
  where a.session_id = p_session and a.set_aside_at is not null
    and coalesce(public.can_see_exam_session(p_session), false)
  order by a.set_aside_at desc;
$$;

revoke all on function public.exam_set_aside_list(uuid) from public, anon;
grant execute on function public.exam_set_aside_list(uuid) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 10. Who can read and change attempts, answers and the exam record
-- ---------------------------------------------------------------------------------------------------------------

-- Attempts: staff read (not set-aside ones: those come from exam_set_aside_list); admins and the paper's teacher
-- change marks only; everything else goes through the functions above. No inserts or deletes from the website.
drop policy if exists exam_attempts_staff_all on public.exam_attempts;
drop policy if exists exam_attempts_staff_select on public.exam_attempts;
drop policy if exists exam_attempts_marker_update on public.exam_attempts;
drop policy if exists exam_attempts_student_own on public.exam_attempts;
drop policy if exists exam_attempts_conductor_select on public.exam_attempts;

create policy exam_attempts_staff_select
  on public.exam_attempts for select to authenticated
  using (set_aside_at is null and coalesce(public.is_staff(), false));

create policy exam_attempts_marker_update
  on public.exam_attempts for update to authenticated
  using (set_aside_at is null and coalesce(public.exam_can_mark_attempt(id), false))
  with check (set_aside_at is null and coalesce(public.exam_can_mark_attempt(id), false));

create policy exam_attempts_student_own
  on public.exam_attempts for select to authenticated
  using (
    set_aside_at is null
    and exists (select 1 from public.student_user_links sul where sul.user_id = auth.uid() and sul.student_id = exam_attempts.student_id)
  );

create policy exam_attempts_conductor_select
  on public.exam_attempts for select to authenticated
  using (set_aside_at is null and coalesce(public.can_conduct_session(session_id), false));

revoke insert, delete, truncate on public.exam_attempts from anon, authenticated;

-- Answers: learners read their own (saving goes through exam_save_answers); staff read; admins and the paper's
-- teacher change marks and feedback only.
drop policy if exists exam_attempt_answers_staff_all on public.exam_attempt_answers;
drop policy if exists exam_attempt_answers_staff_select on public.exam_attempt_answers;
drop policy if exists exam_attempt_answers_marker_update on public.exam_attempt_answers;
drop policy if exists exam_attempt_answers_student_own on public.exam_attempt_answers;

create policy exam_attempt_answers_staff_select
  on public.exam_attempt_answers for select to authenticated
  using (coalesce(public.is_staff(), false));

create policy exam_attempt_answers_marker_update
  on public.exam_attempt_answers for update to authenticated
  using (coalesce(public.exam_can_mark_attempt(attempt_id), false))
  with check (coalesce(public.exam_can_mark_attempt(attempt_id), false));

revoke insert, delete, truncate on public.exam_attempt_answers from anon, authenticated;

-- The exam record (locks, unlocks, extra time, hand-ins, set-asides, re-marks): written only by the functions.
drop policy if exists exam_malpractice_staff_all on public.exam_malpractice_events;
drop policy if exists exam_malpractice_staff_select on public.exam_malpractice_events;
create policy exam_malpractice_staff_select
  on public.exam_malpractice_events for select to authenticated
  using (coalesce(public.is_staff(), false));

revoke insert, update, delete, truncate on public.exam_malpractice_events from anon, authenticated;

-- Marks changed directly (the marking pages) are checked and logged. Only marks may change that way.
-- The checks run as the person making the change (not security definer, see exam_sessions_guard_changes) and set a
-- flag; the logging trigger (security definer, after the change) writes the record and clears the flag.
create or replace function public.exam_attempts_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_allowed text[] := array['obtained_marks', 'max_marks', 'percent', 'status', 'graded_at', 'updated_at'];
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if (to_jsonb(new) - v_allowed) is distinct from (to_jsonb(old) - v_allowed) then
    raise exception 'Only marks can be changed here. Use the exam room or the admin tools for anything else.';
  end if;
  if new.status is distinct from old.status and (new.status not in ('submitted', 'graded') or old.submitted_at is null) then
    raise exception 'Only a handed-in exam can be marked.';
  end if;
  if new.obtained_marks is distinct from old.obtained_marks or new.max_marks is distinct from old.max_marks then
    if new.obtained_marks < 0 or new.max_marks < 0 or new.obtained_marks > new.max_marks then
      raise exception 'Marks must be 0 or more, and not more than the total.';
    end if;
    perform set_config('app.exam_marks_edit', 'on', true);
  end if;
  return new;
end;
$$;

drop trigger if exists exam_attempts_guard on public.exam_attempts;
create trigger exam_attempts_guard
  before update on public.exam_attempts
  for each row execute function public.exam_attempts_guard();

create or replace function public.exam_attempts_log_marks()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('app.exam_marks_edit', true), '') <> 'on' then
    return null;
  end if;
  perform set_config('app.exam_marks_edit', '', true);
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (new.id, 'marks_edited', jsonb_build_object(
    'from', jsonb_build_object('obtained_marks', old.obtained_marks, 'max_marks', old.max_marks),
    'to', jsonb_build_object('obtained_marks', new.obtained_marks, 'max_marks', new.max_marks),
    'by', auth.uid(), 'by_name', public.exam_actor_name()));
  return null;
end;
$$;

drop trigger if exists exam_attempts_log_marks on public.exam_attempts;
create trigger exam_attempts_log_marks
  after update on public.exam_attempts
  for each row execute function public.exam_attempts_log_marks();

create or replace function public.exam_answers_guard()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_allowed text[] := array['awarded_marks', 'feedback', 'marked_at', 'marked_by', 'updated_at'];
  v_max numeric;
begin
  if current_user not in ('authenticated', 'anon') then
    return new;
  end if;
  if tg_op <> 'UPDATE' then
    raise exception 'Answers are saved from the exam page.';
  end if;
  if (to_jsonb(new) - v_allowed) is distinct from (to_jsonb(old) - v_allowed) then
    raise exception 'Only the marks and feedback on an answer can be changed.';
  end if;
  select q.marks into v_max from public.exam_questions q where q.id = new.question_id;
  if new.awarded_marks < 0 or (v_max is not null and new.awarded_marks > v_max) then
    raise exception 'Give between 0 and % marks for this answer.', coalesce(v_max, 0);
  end if;
  new.marked_by := auth.uid();
  new.marked_at := coalesce(new.marked_at, now());
  if new.awarded_marks is distinct from old.awarded_marks then
    perform set_config('app.exam_answer_marked', 'on', true);
  end if;
  return new;
end;
$$;

drop trigger if exists exam_answers_guard on public.exam_attempt_answers;
create trigger exam_answers_guard
  before insert or update on public.exam_attempt_answers
  for each row execute function public.exam_answers_guard();

create or replace function public.exam_answers_log_marks()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('app.exam_answer_marked', true), '') <> 'on' then
    return null;
  end if;
  perform set_config('app.exam_answer_marked', '', true);
  insert into public.exam_malpractice_events (attempt_id, event_type, event_data)
  values (new.attempt_id, 'answer_marked', jsonb_build_object(
    'question_id', new.question_id, 'from', old.awarded_marks, 'to', new.awarded_marks,
    'by', auth.uid(), 'by_name', public.exam_actor_name()));
  return null;
end;
$$;

drop trigger if exists exam_answers_log_marks on public.exam_attempt_answers;
create trigger exam_answers_log_marks
  after update on public.exam_attempt_answers
  for each row execute function public.exam_answers_log_marks();

-- ---------------------------------------------------------------------------------------------------------------
-- 11. Staff exam views leave set-aside attempts out (same columns as 20261123_view_row_checks)
-- ---------------------------------------------------------------------------------------------------------------

create or replace view public.exam_attempt_list_v as
select
  a.id as attempt_id,
  a.session_id,
  a.student_id,
  st.admission_number,
  st.first_name,
  st.last_name,
  a.obtained_marks,
  a.max_marks,
  a.percent,
  a.status,
  a.locked_at,
  a.lock_count,
  a.started_at,
  a.submitted_at
from public.exam_attempts a
join public.students st on st.id = a.student_id
where a.set_aside_at is null
  and public.can_see_exam_session(a.session_id);

create or replace view public.exam_session_summary_v as
select
  s.id as session_id,
  s.test_id,
  t.name as test_name,
  t.subject_id,
  sub.name as subject_name,
  s.class_id,
  c.level as class_level,
  c.name as class_name,
  s.starts_at,
  s.ends_at,
  s.status,
  count(a.id) filter (where a.submitted_at is not null) as completions,
  count(a.id) filter (where a.submitted_at is null) as pending,
  count(a.id) filter (where a.locked_at is not null) as locked,
  coalesce(avg(a.percent), 0) as average_percent,
  coalesce(max(a.percent), 0) as highest_percent,
  coalesce(min(a.percent), 0) as lowest_percent
from public.exam_test_sessions s
join public.exam_tests t on t.id = s.test_id
left join public.subjects sub on sub.id = t.subject_id
left join public.classes c on c.id = s.class_id
left join public.exam_attempts a on a.session_id = s.id and a.set_aside_at is null
where public.can_see_exam_session(s.id)
group by s.id, s.test_id, t.name, t.subject_id, sub.name, s.class_id, c.level, c.name, s.starts_at, s.ends_at, s.status;

revoke all on public.exam_attempt_list_v from anon, authenticated;
revoke all on public.exam_session_summary_v from anon, authenticated;
grant select on public.exam_attempt_list_v to authenticated;
grant select on public.exam_session_summary_v to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- How many attempts look affected by lost answers: docs/checks/2026-11-30_cbt_lost_answers.sql (read only; works
-- before and after this file).
-- ---------------------------------------------------------------------------------------------------------------

-- Faster access rules (see docs/migrations/20261201_faster_access_rules.sql)
-- ---------------------------------------------------------------------------------------------------------------
-- 1. "My list" helpers, worked out once per request
-- ---------------------------------------------------------------------------------------------------------------

-- Admins, and staff other than teachers, see every class (the first two parts of staff_can_class()).
create or replace function public.rls_staff_sees_all_classes()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() is distinct from 'teacher');
$$;

-- Classes this person is the class teacher of (active), whatever their role: the same rows teacher_has_class() reads.
create or replace function public.rls_assigned_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct tca.class_id), '{}')
  from public.teacher_class_assignments tca
  where tca.teacher_id = auth.uid() and tca.active = true;
$$;

-- Classes a teacher may manage under staff_can_class(): their own classes, and only when their role is teacher.
create or replace function public.rls_teacher_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() = 'teacher' then public.rls_assigned_class_ids() else '{}'::uuid[] end;
$$;

-- Classes this person teaches a subject in (active): the second half of teacher_has_class_or_subject().
create or replace function public.rls_subject_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct a.class_id), '{}')
  from public.teacher_subject_assignments a
  where a.teacher_id = auth.uid() and a.active = true;
$$;

-- Exam papers a teacher made (the teacher part of can_manage_test()); empty for everyone else.
create or replace function public.rls_own_test_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() = 'teacher'
    then (select coalesce(array_agg(t.id), '{}') from public.exam_tests t where t.created_by = auth.uid())
    else '{}'::uuid[] end;
$$;

-- Assessments a teacher may enter scores for (the teacher part of can_edit_results(), via can_manage_assessment()).
-- Same test as teacher_teaches(class, subject), done for all assessments at once: the teacher has that subject in
-- that class, or is the class teacher and (no subject, or the class has no subject list, or the subject is on it).
create or replace function public.rls_teacher_assessment_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() is not distinct from 'teacher'
    then (
      select coalesce(array_agg(a.id), '{}')
      from public.academic_assessments a
      where exists (
          select 1 from public.teacher_subject_assignments t
          where t.teacher_id = auth.uid() and t.active = true and t.class_id = a.class_id and t.subject_id = a.subject_id
        )
        or (
          a.class_id = any ((select public.rls_assigned_class_ids())::uuid[])
          and (
            a.subject_id is null
            or not exists (select 1 from public.class_subjects cs where cs.class_id = a.class_id)
            or exists (select 1 from public.class_subjects cs where cs.class_id = a.class_id and cs.subject_id = a.subject_id)
          )
        )
    )
    else '{}'::uuid[] end;
$$;

-- Exam sessions this person conducts (can_conduct_session()).
create or replace function public.rls_conducted_session_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct sc.session_id), '{}')
  from public.exam_conductor_user_links l
  join public.exam_session_conductors sc on sc.conductor_id = l.conductor_id
  where l.user_id = auth.uid();
$$;

-- Exam sessions a teacher sees (teacher_sees_session()): their own paper, a session for their class, a session for a
-- class they teach the paper's subject in, or one they conduct. (teacher_teaches() for a class teacher is already
-- covered by "their class", so only the subject-teacher part is repeated here.)
create or replace function public.rls_teacher_session_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(s.id), '{}')
  from public.exam_test_sessions s
  join public.exam_tests t on t.id = s.test_id
  where t.created_by = auth.uid()
    or (s.class_id is not null and s.class_id = any ((select public.rls_assigned_class_ids())::uuid[]))
    or (s.class_id is not null and exists (
          select 1 from public.teacher_subject_assignments a
          where a.teacher_id = auth.uid() and a.active = true and a.class_id = s.class_id and a.subject_id = t.subject_id
        ))
    or s.id = any ((select public.rls_conducted_session_ids())::uuid[]);
$$;

-- Exam sessions a learner sees (learner_sees_session()): open sessions for their class whose paper is approved, or
-- whose results are released. Worked out once per request; now() is the same for the whole request either way.
create or replace function public.rls_learner_session_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct s.id), '{}')
  from public.exam_test_sessions s
  join public.student_user_links sul on sul.user_id = auth.uid()
  join public.students st on st.id = sul.student_id
  where s.active = true
    and s.class_id = st.class_id
    and (
      s.results_released_at is not null
      or (
        s.status = 'active'
        and (s.starts_at is null or s.starts_at <= now())
        and (s.ends_at is null or s.ends_at >= now())
        and exists (select 1 from public.exam_tests t where t.id = s.test_id and t.approval_status = 'approved')
      )
    );
$$;

-- Same answer as can_schedule_test(); the rule below only calls it for the teacher's own papers (for anyone else it is
-- false unless they are an admin), so a teacher's list no longer runs it for every session in the school.
create or replace function public.rls_can_schedule_test(p_test uuid, p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.can_schedule_test(p_test, p_class), false);
$$;

-- The learner record(s) this account belongs to (the "learner sees their own" rules).
create or replace function public.rls_my_learner_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(sul.student_id), '{}')
  from public.student_user_links sul
  where sul.user_id = auth.uid();
$$;

-- The children of a parent account (the "parent sees their children" rules).
create or replace function public.rls_my_children_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct sg.student_id), '{}')
  from public.guardian_user_links gul
  join public.student_guardians sg on sg.guardian_id = gul.guardian_id
  where gul.user_id = auth.uid();
$$;

-- The guardian record(s) of a parent account (family and fee rules).
create or replace function public.rls_my_guardian_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(gul.guardian_id), '{}')
  from public.guardian_user_links gul
  where gul.user_id = auth.uid();
$$;

-- What a person teaches, as "class:subject" keys, for teacher_teaches(class, subject) worked out once:
--   "c:s" a subject they teach in a class, or a subject on the list of a class they are class teacher of;
--   "c:"  a class they are class teacher of (a check with no subject); "c:*" such a class that has no subject list
--   (then every subject counts, as in teacher_teaches()).
create or replace function public.rls_teacher_subject_keys()
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  with mine as (select unnest(public.rls_assigned_class_ids()) as class_id)
  select coalesce(array_agg(distinct k), '{}') from (
    select a.class_id::text || ':' || a.subject_id::text as k
    from public.teacher_subject_assignments a
    where a.teacher_id = auth.uid() and a.active = true
    union all
    select m.class_id::text || ':' from mine m
    union all
    select m.class_id::text || ':*' from mine m
    where not exists (select 1 from public.class_subjects cs where cs.class_id = m.class_id)
    union all
    select cs.class_id::text || ':' || cs.subject_id::text
    from public.class_subjects cs join mine m on m.class_id = cs.class_id
  ) keys;
$$;

-- Assessments a parent's children or a learner have a score in (portal_can_see_assessment()).
create or replace function public.rls_portal_assessment_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct s.assessment_id), '{}')
  from public.academic_assessment_scores s
  where s.student_id = any ((select public.rls_my_children_ids())::uuid[])
     or s.student_id = any ((select public.rls_my_learner_ids())::uuid[]);
$$;

-- They only ever describe the person asking, so the same people who could run the checks they replace may run them.
revoke all on function public.rls_staff_sees_all_classes() from public;
revoke all on function public.rls_portal_assessment_ids() from public;
revoke all on function public.rls_teacher_subject_keys() from public;
revoke all on function public.rls_my_guardian_ids() from public;
revoke all on function public.rls_my_children_ids() from public;
revoke all on function public.rls_my_learner_ids() from public;
revoke all on function public.rls_assigned_class_ids() from public;
revoke all on function public.rls_teacher_class_ids() from public;
revoke all on function public.rls_subject_class_ids() from public;
revoke all on function public.rls_own_test_ids() from public;
revoke all on function public.rls_teacher_assessment_ids() from public;
revoke all on function public.rls_conducted_session_ids() from public;
revoke all on function public.rls_teacher_session_ids() from public;
revoke all on function public.rls_learner_session_ids() from public;
revoke all on function public.rls_can_schedule_test(uuid, uuid) from public;
grant execute on function public.rls_staff_sees_all_classes() to anon, authenticated, service_role;
grant execute on function public.rls_portal_assessment_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_subject_keys() to anon, authenticated, service_role;
grant execute on function public.rls_my_guardian_ids() to anon, authenticated, service_role;
grant execute on function public.rls_my_children_ids() to anon, authenticated, service_role;
grant execute on function public.rls_my_learner_ids() to anon, authenticated, service_role;
grant execute on function public.rls_assigned_class_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_class_ids() to anon, authenticated, service_role;
grant execute on function public.rls_subject_class_ids() to anon, authenticated, service_role;
grant execute on function public.rls_own_test_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_assessment_ids() to anon, authenticated, service_role;
grant execute on function public.rls_conducted_session_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_session_ids() to anon, authenticated, service_role;
grant execute on function public.rls_learner_session_ids() to anon, authenticated, service_role;
grant execute on function public.rls_can_schedule_test(uuid, uuid) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Rewrite the rules
-- ---------------------------------------------------------------------------------------------------------------
-- The way back: each rule as it was before its first rewrite is kept here (only service role / the SQL editor can
-- read it). docs/migrations/20261201_faster_access_rules_undo.sql puts them back.
create table if not exists public.rls_policies_before_20261201 (
  tablename text not null,
  policyname text not null,
  qual text,
  with_check text,
  saved_at timestamptz not null default now(),
  primary key (tablename, policyname)
);
alter table public.rls_policies_before_20261201 enable row level security;
revoke all on table public.rls_policies_before_20261201 from anon, authenticated;

do $rewrite$
declare
  r record;
  v_qual text;
  v_check text;
  v_new_qual text;
  v_new_check text;
  v_changed int := 0;
  v_fn record;
  -- Row checks rewritten to "in my list" (argument = a column, e.g. class_id or s.id). Each replacement gives the same answer
  -- as the function it replaces; see the comments on the rls_* functions above.
  v_row_rules jsonb := jsonb_build_array(
    jsonb_build_array('public.staff_can_class',
      '(( SELECT public.rls_staff_sees_all_classes() AS a) OR COALESCE((\1 = ANY ((( SELECT public.rls_teacher_class_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.teacher_has_class_or_subject',
      '(COALESCE((\1 = ANY ((( SELECT public.rls_assigned_class_ids() AS a))::uuid[])), false) OR COALESCE((\1 = ANY ((( SELECT public.rls_subject_class_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.teacher_has_class',
      'COALESCE((\1 = ANY ((( SELECT public.rls_assigned_class_ids() AS a))::uuid[])), false)'),
    jsonb_build_array('public.can_manage_test',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR COALESCE((\1 = ANY ((( SELECT public.rls_own_test_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.can_manage_assessment',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR COALESCE((\1 = ANY ((( SELECT public.rls_teacher_assessment_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.teacher_sees_session',
      'COALESCE((\1 = ANY ((( SELECT public.rls_teacher_session_ids() AS a))::uuid[])), false)'),
    jsonb_build_array('public.can_conduct_session',
      'COALESCE((\1 = ANY ((( SELECT public.rls_conducted_session_ids() AS a))::uuid[])), false)'),
    jsonb_build_array('public.learner_sees_session',
      'COALESCE((\1 = ANY ((( SELECT public.rls_learner_session_ids() AS a))::uuid[])), false)')
  );
  v_rule jsonb;
begin
  -- Read and write the rules with every name written in full (public.…, auth.…), so nothing depends on search_path.
  perform set_config('search_path', '', true);

  for r in
    select pol.polname, c.relname,
           pg_get_expr(pol.polqual, pol.polrelid) as qual,
           pg_get_expr(pol.polwithcheck, pol.polrelid) as with_check
    from pg_catalog.pg_policy pol
    join pg_catalog.pg_class c on c.oid = pol.polrelid
    where c.relnamespace = 'public'::regnamespace
  loop
    v_new_qual := r.qual;
    v_new_check := r.with_check;

    -- 2a. Row checks on the busy tables.
    for v_rule in select * from jsonb_array_elements(v_row_rules) loop
      v_new_qual := regexp_replace(v_new_qual, replace(v_rule->>0, '.', '\.') || '\(([a-z_][a-z0-9_]*(?:\.[a-z_][a-z0-9_]*)?)\)', v_rule->>1, 'g');
      v_new_check := regexp_replace(v_new_check, replace(v_rule->>0, '.', '\.') || '\(([a-z_][a-z0-9_]*(?:\.[a-z_][a-z0-9_]*)?)\)', v_rule->>1, 'g');
    end loop;
    -- can_schedule_test(paper, class): admins, or the teacher's own paper and then the full check.
    v_new_qual := regexp_replace(v_new_qual,
      'public\.can_schedule_test\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR (COALESCE((\1 = ANY ((( SELECT public.rls_own_test_ids() AS a))::uuid[])), false) AND public.rls_can_schedule_test(\1, \2)))', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.can_schedule_test\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR (COALESCE((\1 = ANY ((( SELECT public.rls_own_test_ids() AS a))::uuid[])), false) AND public.rls_can_schedule_test(\1, \2)))', 'g');

    -- 2a2. "Is this my own / my child's / my family's row" lookups, written the usual way, become lists too.
    v_new_qual := regexp_replace(v_new_qual,
      '\(EXISTS \( SELECT 1\s+FROM public\.student_user_links sul\s+WHERE \(\(sul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sul\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_learner_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      '\(EXISTS \( SELECT 1\s+FROM public\.student_user_links sul\s+WHERE \(\(sul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sul\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_learner_ids() AS a))::uuid[])), false)', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      '\(EXISTS \( SELECT 1\s+FROM \(public\.guardian_user_links gul\s+JOIN public\.student_guardians sg ON \(\(sg\.guardian_id = gul\.guardian_id\)\)\)\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sg\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_children_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      '\(EXISTS \( SELECT 1\s+FROM \(public\.guardian_user_links gul\s+JOIN public\.student_guardians sg ON \(\(sg\.guardian_id = gul\.guardian_id\)\)\)\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sg\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_children_ids() AS a))::uuid[])), false)', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      '\(EXISTS \( SELECT 1\s+FROM public\.guardian_user_links gul\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(gul\.guardian_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_guardian_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      '\(EXISTS \( SELECT 1\s+FROM public\.guardian_user_links gul\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(gul\.guardian_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_guardian_ids() AS a))::uuid[])), false)', 'g');

    -- 2a3. Results checks (class, subject): admins / other staff, or a class and subject the teacher teaches.
    v_new_qual := regexp_replace(v_new_qual,
      'public\.can_manage_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(( SELECT public.rls_staff_sees_all_classes() AS a) OR ((( SELECT public."current_role"() AS a) = ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.can_manage_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(( SELECT public.rls_staff_sees_all_classes() AS a) OR ((( SELECT public."current_role"() AS a) = ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      'public\.can_edit_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR ((( SELECT public."current_role"() AS a) IS NOT DISTINCT FROM ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.can_edit_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR ((( SELECT public."current_role"() AS a) IS NOT DISTINCT FROM ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      'public\.teacher_teaches\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      'COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.teacher_teaches\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      'COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      'public\.portal_can_see_assessment\(([a-z_][a-z0-9_.]*)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_portal_assessment_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.portal_can_see_assessment\(([a-z_][a-z0-9_.]*)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_portal_assessment_ids() AS a))::uuid[])), false)', 'g');

    -- 2b. Checks with no arguments that cannot change during a request: work them out once.
    for v_fn in
      select n.nspname, p.proname,
             pg_catalog.quote_ident(n.nspname) || '.' || pg_catalog.quote_ident(p.proname) || '()' as call
      from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('public', 'auth')
        and p.pronargs = 0
        and p.prokind = 'f'
        and not p.proretset
        and p.provolatile in ('s', 'i')
        and p.prorettype <> 'trigger'::regtype
    loop
      -- Skip calls already written as "SELECT f()" (also makes this safe to run twice).
      v_new_qual := regexp_replace(v_new_qual,
        '(?<!SELECT )' || regexp_replace(v_fn.call, '([.()"])', '\\\1', 'g'),
        '( SELECT ' || v_fn.call || ' AS a)', 'g');
      v_new_check := regexp_replace(v_new_check,
        '(?<!SELECT )' || regexp_replace(v_fn.call, '([.()"])', '\\\1', 'g'),
        '( SELECT ' || v_fn.call || ' AS a)', 'g');
    end loop;

    if v_new_qual is distinct from r.qual or v_new_check is distinct from r.with_check then
      insert into public.rls_policies_before_20261201 (tablename, policyname, qual, with_check)
      values (r.relname, r.polname, r.qual, r.with_check)
      on conflict (tablename, policyname) do nothing;
      execute format('alter policy %I on public.%I%s%s',
        r.polname, r.relname,
        case when v_new_qual is not null then ' using (' || v_new_qual || ')' else '' end,
        case when v_new_check is not null then ' with check (' || v_new_check || ')' else '' end);
      v_changed := v_changed + 1;
    end if;
  end loop;

  raise notice 'Access rules made faster: % rules rewritten.', v_changed;
  -- Anything left calling the row checks (an argument that is not a plain column) still works, just not faster.
  for r in
    select c.relname, pol.polname
    from pg_catalog.pg_policy pol
    join pg_catalog.pg_class c on c.oid = pol.polrelid
    where c.relnamespace = 'public'::regnamespace
      and coalesce(pg_get_expr(pol.polqual, pol.polrelid), '') || coalesce(pg_get_expr(pol.polwithcheck, pol.polrelid), '')
          ~ 'public\.(staff_can_class|teacher_has_class|teacher_has_class_or_subject|can_manage_test|can_manage_assessment|teacher_sees_session|can_conduct_session|learner_sees_session|can_schedule_test|can_manage_results|can_edit_results|teacher_teaches|portal_can_see_assessment)\('
  loop
    raise notice 'Not rewritten (still correct, not faster): % on %', r.polname, r.relname;
  end loop;
end
$rewrite$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Indexes
-- ---------------------------------------------------------------------------------------------------------------
-- "Who is in today" (dashboard) and class registers read attendance by date and by class and date.
create index if not exists student_attendance_date_idx on public.student_attendance(date);
create index if not exists student_attendance_class_date_idx on public.student_attendance(class_id, date);
-- A teacher's own exam papers (rls_own_test_ids, the Tests page).
create index if not exists exam_tests_created_by_idx on public.exam_tests(created_by);

reset lock_timeout;

-- Results and certificates by section, who signs them, and e-signatures (see docs/migrations/20261210_result_signing.sql)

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

-- Who may view a class's report cards (see docs/migrations/20261211_report_card_viewers.sql)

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

-- Report card comments logged; signatures end when comments change (see docs/migrations/20261212_report_comment_log.sql)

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

-- ===== From migrations/20261215_support_staff_roles.sql =====
-- New staff roles: clerk, security and cleaner (15 Dec 2026). Safe to run twice.
--
-- Run this file ON ITS OWN first, then 20261215b_support_staff_and_hours.sql: Postgres can't use a new enum value
-- in the same transaction that adds it.
--
-- These are "support staff": they sign in and out, see their own attendance and absences, the school policies,
-- the Learn Centre and their profile. They are deliberately NOT in is_staff(), so they can't read learners,
-- classes, results, money or messages (every existing access rule keeps them out).

alter type public.app_role add value if not exists 'clerk';
alter type public.app_role add value if not exists 'security';
alter type public.app_role add value if not exists 'cleaner';

-- ===== From migrations/20261215b_support_staff_and_hours.sql =====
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

-- ===== From migrations/20261215c_subject_sections.sql =====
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

notify pgrst, 'reload schema';
