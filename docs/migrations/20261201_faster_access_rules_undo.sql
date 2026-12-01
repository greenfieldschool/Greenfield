-- Undo "Faster access rules" (20261201_faster_access_rules.sql): put every access rule back exactly as it was before
-- its first rewrite, from the copies that file saved in public.rls_policies_before_20261201.
-- Only needed if something goes wrong after the change. Safe to run twice. Leaves the rls_* functions and the indexes
-- (harmless when unused). Rules that were dropped or renamed since are skipped and listed.
do $undo$
declare
  r record;
  v_done int := 0;
begin
  perform set_config('search_path', '', true);
  for r in select * from public.rls_policies_before_20261201 order by tablename, policyname loop
    if exists (
      select 1 from pg_catalog.pg_policy pol join pg_catalog.pg_class c on c.oid = pol.polrelid
      where c.relnamespace = 'public'::regnamespace and c.relname = r.tablename and pol.polname = r.policyname
    ) then
      execute format('alter policy %I on public.%I%s%s', r.policyname, r.tablename,
        case when r.qual is not null then ' using (' || r.qual || ')' else '' end,
        case when r.with_check is not null then ' with check (' || r.with_check || ')' else '' end);
      v_done := v_done + 1;
    else
      raise notice 'Skipped (rule no longer exists): % on %', r.policyname, r.tablename;
    end if;
  end loop;
  raise notice 'Access rules put back: %', v_done;
end
$undo$;
