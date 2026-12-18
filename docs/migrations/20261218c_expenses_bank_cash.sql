-- Expenses: bank and cash, cheque numbers, receipts, edits with a history, and a cash book (school request,
-- 18 Dec 2026: "Adjustment/upgrade of the expense management section").
--
-- * Every expense says where the money came from: Bank or Cash (paid_from), and how (transfer, cheque, POS/card,
--   direct debit, or cash). A cheque payment needs its cheque number. Existing records are filled in from their
--   method where it is clear (CASH -> cash, POS -> bank); the others show "Not stated" until an admin edits them.
-- * The year and term are worked out from the date (the term that covers it, or the term just before it in a
--   holiday), unless the admin picks a term.
-- * Expenses are saved and changed only through finance_save_expense(): admins only, a reason for every change, and
--   each change kept in finance_expense_events (who, when, what changed from and to). Voiding is logged there too.
-- * Receipts and other evidence go in a private "expense-files" store that only admins can open.
-- * A cash book: opening balance, cash drawn from the bank, cash received, cash paid into the bank and cash counts
--   (finance_cash_entries). The book also reads cash fee payments, cash expenses and spending requests paid in cash
--   (and the change returned), so nothing is typed twice.
-- * A starting list of expense categories (budget sectors), added only where the name is new.
--
-- Run AFTER 20261218b_staff_location_tighter.sql. Safe to run twice. The SQL editor may warn about "destructive
-- operations" because policies, triggers and functions are dropped and created again; that is expected.

-- ---------------------------------------------------------------------------------------------------------------
-- 1. New details on each expense

alter table public.finance_expenses add column if not exists paid_from text;
alter table public.finance_expenses add column if not exists cheque_number text;
alter table public.finance_expenses add column if not exists remarks text;
alter table public.finance_expenses add column if not exists updated_by uuid references auth.users(id) on delete set null;

alter table public.finance_expenses drop constraint if exists finance_expenses_paid_from_check;
alter table public.finance_expenses add constraint finance_expenses_paid_from_check
  check (paid_from is null or paid_from in ('bank', 'cash'));
alter table public.finance_expenses drop constraint if exists finance_expenses_cheque_check;
alter table public.finance_expenses add constraint finance_expenses_cheque_check
  check (cheque_number is null or paid_from = 'bank');

create index if not exists finance_expenses_paid_from_idx on public.finance_expenses (paid_from, spent_at);
create index if not exists finance_expenses_category_idx on public.finance_expenses (category_id, spent_at);

-- Where the money came from, read from the method when nobody said (spending requests, older records).
create or replace function public.expense_paid_from_of(p_method text)
returns text
language sql
immutable
as $$
  select case
    when lower(btrim(coalesce(p_method, ''))) = 'cash' then 'cash'
    when lower(btrim(coalesce(p_method, ''))) in ('pos', 'transfer', 'cheque', 'direct_debit', 'bank', 'bank_app', 'paystack', 'bank transfer')
      then 'bank'
    else null
  end;
$$;

-- The term an expense belongs to: the one covering its date (Lagos), else the latest term that had started.
create or replace function public.expense_term_for(p_at timestamptz)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select id from (
    select t.id, 0 as pick, t.starts_on
      from public.academic_terms t
     where (p_at at time zone 'Africa/Lagos')::date between t.starts_on and t.ends_on
    union all
    select t.id, 1, t.starts_on
      from public.academic_terms t
     where t.starts_on <= (p_at at time zone 'Africa/Lagos')::date
  ) x
  order by pick, starts_on desc nulls last
  limit 1;
$$;

create or replace function public.finance_expenses_fill()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.paid_from is null then
    new.paid_from := public.expense_paid_from_of(new.method);
  end if;
  if new.academic_term_id is null and new.spent_at is not null then
    new.academic_term_id := public.expense_term_for(new.spent_at);
  end if;
  if new.academic_term_id is not null then
    new.academic_year_id := coalesce((select academic_year_id from public.academic_terms where id = new.academic_term_id), new.academic_year_id);
  end if;
  return new;
end;
$$;

revoke all on function public.finance_expenses_fill() from public, anon, authenticated;
revoke all on function public.expense_term_for(timestamptz) from public, anon;
grant execute on function public.expense_term_for(timestamptz) to authenticated;

drop trigger if exists finance_expenses_fill on public.finance_expenses;
create trigger finance_expenses_fill
  before insert or update of paid_from, method, spent_at, academic_term_id on public.finance_expenses
  for each row execute function public.finance_expenses_fill();

-- Existing records: where the money came from, when the method says so.
update public.finance_expenses
   set paid_from = public.expense_paid_from_of(method)
 where paid_from is null and public.expense_paid_from_of(method) is not null;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. History of every expense (created, edited, voided)

create table if not exists public.finance_expense_events (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.finance_expenses(id) on delete restrict,
  action text not null check (action in ('created', 'edited', 'voided')),
  changes jsonb not null default '{}'::jsonb,
  reason text,
  done_by uuid references auth.users(id) on delete set null,
  done_by_name text,
  created_at timestamptz not null default now()
);
create index if not exists finance_expense_events_expense_idx on public.finance_expense_events (expense_id, created_at desc);

alter table public.finance_expense_events enable row level security;
drop policy if exists finance_expense_events_admin_read on public.finance_expense_events;
create policy finance_expense_events_admin_read on public.finance_expense_events
  for select to authenticated using (( select coalesce(public.is_admin(), false) ));
revoke insert, update, delete, truncate on public.finance_expense_events from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Saving an expense (new or changed): the only way in for people

create or replace function public.finance_save_expense(p_id uuid, p jsonb, p_reason text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  old_row public.finance_expenses;
  new_id uuid;
  v_paid_from text := nullif(btrim(coalesce(p->>'paid_from', '')), '');
  v_method text := nullif(btrim(coalesce(p->>'method', '')), '');
  v_cheque text := nullif(btrim(coalesce(p->>'cheque_number', '')), '');
  v_category uuid := nullif(p->>'category_id', '')::uuid;
  v_description text := nullif(btrim(coalesce(p->>'description', '')), '');
  v_vendor text := nullif(btrim(coalesce(p->>'vendor_name', '')), '');
  v_remarks text := nullif(btrim(coalesce(p->>'remarks', '')), '');
  v_reference text := nullif(btrim(coalesce(p->>'reference', '')), '');
  v_currency text := upper(coalesce(nullif(btrim(p->>'currency'), ''), 'NGN'));
  v_amount numeric;
  v_spent timestamptz;
  v_term uuid := nullif(p->>'academic_term_id', '')::uuid;
  v_file text := nullif(btrim(coalesce(p->>'attachment_path', '')), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_changes jsonb := '{}'::jsonb;
  k text;
  after_row public.finance_expenses;
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can record or change expenses.';
  end if;

  begin
    v_amount := round((p->>'amount')::numeric, 2);
  exception when others then
    raise exception 'Enter the amount as a number.';
  end;
  if v_amount is null or v_amount <= 0 or v_amount > 1000000000 then
    raise exception 'Enter an amount greater than zero.';
  end if;
  begin
    v_spent := (p->>'spent_at')::timestamptz;
  exception when others then
    raise exception 'Enter the date the money was spent.';
  end;
  if v_spent is null then
    raise exception 'Enter the date the money was spent.';
  end if;
  if v_spent > now() + interval '1 day' then
    raise exception 'The date can''t be in the future.';
  end if;
  if v_currency not in ('NGN', 'USD', 'GBP', 'EUR') then
    raise exception 'Choose a currency from the list.';
  end if;
  if v_paid_from is null or v_paid_from not in ('bank', 'cash') then
    raise exception 'Choose where the money came from: Bank or Cash.';
  end if;
  if v_paid_from = 'cash' then
    v_method := 'cash';
    v_cheque := null;
  elsif v_method is null or v_method not in ('transfer', 'cheque', 'pos', 'direct_debit') then
    raise exception 'Choose how the bank paid: transfer, cheque, POS or card, or direct debit.';
  end if;
  if v_method = 'cheque' and v_cheque is null then
    raise exception 'Enter the cheque number.';
  end if;
  if v_method <> 'cheque' then
    v_cheque := null;
  end if;
  if v_category is null or not exists (select 1 from public.expense_categories where id = v_category) then
    raise exception 'Choose a category.';
  end if;
  if v_description is null then
    raise exception 'Say what the money was spent on.';
  end if;
  if v_term is not null and not exists (select 1 from public.academic_terms where id = v_term) then
    raise exception 'Choose a term from the list.';
  end if;
  if v_file is not null and v_file not like 'expenses/%' then
    raise exception 'The supporting document could not be attached. Upload it again.';
  end if;
  if length(coalesce(v_description, '')) > 500 or length(coalesce(v_remarks, '')) > 1000
     or length(coalesce(v_vendor, '')) > 200 or length(coalesce(v_cheque, '')) > 40 or length(coalesce(v_reference, '')) > 120 then
    raise exception 'One of the boxes is too long. Shorten it and try again.';
  end if;

  if p_id is null then
    insert into public.finance_expenses
      (category_id, vendor_name, description, amount, currency, method, paid_from, cheque_number, reference,
       remarks, spent_at, academic_term_id, attachment_path, created_by)
    values
      (v_category, v_vendor, v_description, v_amount, v_currency, v_method, v_paid_from, v_cheque, v_reference,
       v_remarks, v_spent, v_term, v_file, auth.uid())
    returning id into new_id;
    insert into public.finance_expense_events (expense_id, action, changes, reason, done_by, done_by_name)
    values (new_id, 'created', '{}'::jsonb, null, auth.uid(), public.student_log_actor_name());
    return new_id;
  end if;

  select * into old_row from public.finance_expenses where id = p_id for update;
  if not found then
    raise exception 'This expense no longer exists.';
  end if;
  if old_row.voided_at is not null then
    raise exception 'This expense was voided, so it can''t be changed.';
  end if;
  if old_row.spending_request_id is not null then
    raise exception 'This expense came from a spending request. Correct it on the request so both stay right.';
  end if;
  if v_reason is null then
    raise exception 'Say why you are changing this expense.';
  end if;

  update public.finance_expenses
     set category_id = v_category, vendor_name = v_vendor, description = v_description, amount = v_amount,
         currency = v_currency, method = v_method, paid_from = v_paid_from, cheque_number = v_cheque,
         reference = v_reference, remarks = v_remarks, spent_at = v_spent,
         -- No term chosen: work it out again from the (possibly new) date.
         academic_term_id = coalesce(v_term, public.expense_term_for(v_spent)),
         attachment_path = coalesce(v_file, old_row.attachment_path),
         updated_by = auth.uid()
   where id = p_id
  returning * into after_row;

  foreach k in array array['category_id', 'vendor_name', 'description', 'amount', 'currency', 'method', 'paid_from',
                           'cheque_number', 'reference', 'remarks', 'spent_at', 'academic_term_id', 'attachment_path'] loop
    if (to_jsonb(old_row) -> k) is distinct from (to_jsonb(after_row) -> k) then
      v_changes := v_changes || jsonb_build_object(k, jsonb_build_array(to_jsonb(old_row) -> k, to_jsonb(after_row) -> k));
    end if;
  end loop;
  if v_changes = '{}'::jsonb then
    raise exception 'Nothing was changed.';
  end if;

  insert into public.finance_expense_events (expense_id, action, changes, reason, done_by, done_by_name)
  values (p_id, 'edited', v_changes, v_reason, auth.uid(), public.student_log_actor_name());
  return p_id;
end;
$$;

revoke all on function public.finance_save_expense(uuid, jsonb, text) from public, anon;
grant execute on function public.finance_save_expense(uuid, jsonb, text) to authenticated;

-- Voiding is logged in the history as well.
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
  insert into public.finance_expense_events (expense_id, action, changes, reason, done_by, done_by_name)
  values (p_id, 'voided', '{}'::jsonb, concat_ws(': ', p_reason, nullif(btrim(coalesce(p_note, '')), '')),
          auth.uid(), public.student_log_actor_name());
end;
$$;

revoke all on function public.finance_void_expense(uuid, text, text) from public, anon;
grant execute on function public.finance_void_expense(uuid, text, text) to authenticated;

-- People no longer insert expenses directly: finance_save_expense() checks and logs. (Spending requests post
-- through their own functions, which run as the owner.)
drop policy if exists finance_expenses_admin_insert on public.finance_expenses;
revoke insert, update, delete, truncate on public.finance_expenses from anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Supporting documents: private, admins only

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('expense-files', 'expense-files', false, 5242880, array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists expense_files_admin_insert on storage.objects;
create policy expense_files_admin_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'expense-files' and (storage.foldername(name))[1] = 'expenses' and coalesce(public.is_admin(), false));
drop policy if exists expense_files_admin_read on storage.objects;
create policy expense_files_admin_read on storage.objects for select to authenticated
  using (bucket_id = 'expense-files' and coalesce(public.is_admin(), false));

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Cash book entries: what the other records can't tell (opening balance, bank <-> cash, other cash in, counts)

create table if not exists public.finance_cash_entries (
  id uuid primary key default gen_random_uuid(),
  entry_date date not null,
  kind text not null check (kind in ('opening', 'withdrawal', 'received', 'deposit', 'count')),
  amount numeric(14,2) not null check (amount >= 0 and amount <= 10000000000),
  note text,
  created_by uuid references auth.users(id) on delete set null,
  created_by_name text,
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid references auth.users(id) on delete set null,
  void_reason text,
  constraint finance_cash_entries_amount_kind check (amount > 0 or kind in ('opening', 'count')),
  constraint finance_cash_entries_void_check check ((voided_at is null) = (void_reason is null))
);
create index if not exists finance_cash_entries_date_idx on public.finance_cash_entries (entry_date, created_at);

alter table public.finance_cash_entries enable row level security;
drop policy if exists finance_cash_entries_admin_read on public.finance_cash_entries;
create policy finance_cash_entries_admin_read on public.finance_cash_entries
  for select to authenticated using (( select coalesce(public.is_admin(), false) ));
revoke insert, update, delete, truncate on public.finance_cash_entries from anon, authenticated;

create or replace function public.finance_cash_entry_save(p_kind text, p_date date, p_amount numeric, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  new_id uuid;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can write in the cash book.';
  end if;
  if p_kind is null or p_kind not in ('opening', 'withdrawal', 'received', 'deposit', 'count') then
    raise exception 'Choose what kind of entry this is.';
  end if;
  if p_date is null or p_date > (now() at time zone 'Africa/Lagos')::date then
    raise exception 'Enter a date that isn''t in the future.';
  end if;
  if p_amount is null or p_amount < 0 or (p_amount = 0 and p_kind not in ('opening', 'count')) or p_amount > 10000000000 then
    raise exception 'Enter an amount greater than zero.';
  end if;
  if p_kind = 'received' and v_note is null then
    raise exception 'Say where the cash came from.';
  end if;
  if length(coalesce(v_note, '')) > 500 then
    raise exception 'The note is too long.';
  end if;
  insert into public.finance_cash_entries (entry_date, kind, amount, note, created_by, created_by_name)
  values (p_date, p_kind, round(p_amount, 2), v_note, auth.uid(), public.student_log_actor_name())
  returning id into new_id;
  return new_id;
end;
$$;

create or replace function public.finance_cash_entry_void(p_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if not coalesce(public.is_admin(), false) then
    raise exception 'Only admins can correct the cash book.';
  end if;
  if v_reason is null then
    raise exception 'Say why this entry is wrong.';
  end if;
  update public.finance_cash_entries
     set voided_at = now(), voided_by = auth.uid(), void_reason = left(v_reason, 300)
   where id = p_id and voided_at is null;
  if not found then
    raise exception 'This entry no longer exists, or was already removed.';
  end if;
end;
$$;

revoke all on function public.finance_cash_entry_save(text, date, numeric, text) from public, anon;
revoke all on function public.finance_cash_entry_void(uuid, text) from public, anon;
grant execute on function public.finance_cash_entry_save(text, date, numeric, text) to authenticated;
grant execute on function public.finance_cash_entry_void(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. A starting list of categories (budget sectors); names that already exist are left alone

insert into public.expense_categories (name, description)
values
  ('Diesel and power', 'Diesel, generator servicing, electricity bills'),
  ('Repairs and maintenance', 'Building, furniture, plumbing, electrical and equipment repairs'),
  ('Stationery and printing', 'Paper, printing, photocopying, report cards, office supplies'),
  ('Teaching materials', 'Books, laboratory items, teaching aids, art and sports materials'),
  ('Food and kitchen', 'Food items, gas, kitchen supplies'),
  ('Cleaning and sanitation', 'Cleaning materials, waste disposal, fumigation'),
  ('Transport and fuel', 'School bus fuel and servicing, transport fares, delivery'),
  ('Water, internet and phone', 'Water supply, internet, phone and data'),
  ('Taxes and levies', 'Government taxes, levies, permits and association dues'),
  ('Events and ceremonies', 'Graduation, prize-giving, sports day, celebrations')
on conflict (name) do nothing;
