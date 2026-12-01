-- For every table with access rules, as each kind of user: rows seen (count + fingerprint), rows an UPDATE touches,
-- rows a DELETE removes (both rolled back), or the error. Run before and after a change; the output must match.
\set ON_ERROR_STOP 1
create temp table eq(persona text, tbl text, op text, result text);
do $$
declare
  p text; t record; cnt bigint; h text; n bigint; col text; cols text;
  personas text[] := array['anon','staff:52','staff:1','staff:10','staff:40','staff:49','staff:51','parentuser:5','learneruser:45','learneruser:250'];
begin
  for t in select c.relname from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and c.relrowsecurity order by 1 loop
    -- Fingerprint only columns that are the same in two separately built copies (no times, no random ids).
    select string_agg(format('%I', a.attname), ', ' order by a.attnum) into cols
    from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
    where a.attrelid = ('public.'||quote_ident(t.relname))::regclass and a.attnum > 0 and not a.attisdropped
      and a.atttypid not in ('timestamptz'::regtype, 'timestamp'::regtype)
      and coalesce(pg_get_expr(d.adbin, d.adrelid), '') !~* 'gen_random_uuid|uuid_generate|now\(|clock_timestamp|random\(';
    select a.attname into col from pg_attribute a where a.attrelid = ('public.'||quote_ident(t.relname))::regclass and a.attnum > 0 and not a.attisdropped order by a.attnum limit 1;
    foreach p in array personas loop
      for op in 1..3 loop
        begin
          if p = 'anon' then execute 'set local role anon'; perform set_config('request.jwt.claims', '', true);
          else execute 'set local role authenticated';
               perform set_config('request.jwt.claims', json_build_object('sub', md5(p)::uuid, 'role', 'authenticated')::text, true);
          end if;
          if op = 1 then
            execute format('select count(*), md5(coalesce(string_agg(x.t, %L order by x.t), %L)) from (select row(%s)::text as t from public.%I r) x', '|', '', coalesce(cols, 'null'), t.relname) into cnt, h;
            raise exception 'RESULT:% %', cnt, h;
          elsif op = 2 then
            execute format('update public.%I set %I = %I', t.relname, col, col); get diagnostics n = row_count;
            raise exception 'RESULT:%', n;
          else
            execute format('delete from public.%I', t.relname); get diagnostics n = row_count;
            raise exception 'RESULT:%', n;
          end if;
        exception when others then
          insert into eq values (p, t.relname, (array['select','update','delete'])[op],
            case when sqlerrm like 'RESULT:%' then substr(sqlerrm, 8) else 'ERROR ' || sqlstate || ' ' || left(regexp_replace(sqlerrm, '[0-9a-f]{8}-[0-9a-f-]{27}', '<id>', 'g'), 120) end);
        end;
      end loop;
    end loop;
  end loop;
end $$;
\pset format unaligned
\pset tuples_only on
select persona || ' | ' || tbl || ' | ' || op || ' | ' || result from eq order by tbl, persona, op;
