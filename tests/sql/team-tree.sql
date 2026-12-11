-- Test pravidel viditelnosti podle stromu týmů proti skutečnému Postgresu.
-- Spouští se po aplikaci všech migrací (viz tests/team-tree-db.test.mjs).
-- Každá kontrola při selhání zvedne výjimku, takže psql skončí chybou.
\set ON_ERROR_STOP on
begin;

alter table auth.users disable trigger all;
insert into public.reporting_system_config (config_key, config_value) values ('company_domain', 'gfsgroup.cz') on conflict do nothing;
create temp table ids (name text primary key, id uuid);
grant all on ids to authenticated;
insert into ids select n, gen_random_uuid() from unnest(array['admin','gd','am','tm1','tm2','fc1','fc2','newbie']) n;
insert into auth.users (id, email) select id, name || '@gfsgroup.cz' from ids;
insert into public.reporting_profiles (id, email, name, position, role, status, manager_id)
select i.id, i.name || '@gfsgroup.cz', i.name, v.pos, v.role::public.reporting_role, 'active', null
from ids i join (values
  ('admin','P','admin'),('gd','GD','manager'),('am','AM','manager'),('tm1','TM','manager'),('tm2','TM','manager'),
  ('fc1','FC','user'),('fc2','FC','user'),('newbie','T','user')) v(name,pos,role) on v.name = i.name;

create function pg_temp.uid(p_name text) returns uuid language sql as $$ select id from ids where name = p_name $$;
update public.reporting_profiles set manager_id = pg_temp.uid('gd')  where id = pg_temp.uid('am');
update public.reporting_profiles set manager_id = pg_temp.uid('am')  where id in (pg_temp.uid('tm1'), pg_temp.uid('tm2'));
update public.reporting_profiles set manager_id = pg_temp.uid('tm1') where id = pg_temp.uid('fc1');
update public.reporting_profiles set manager_id = pg_temp.uid('tm2') where id = pg_temp.uid('fc2');

insert into public.reporting_projects (owner_id, period_start, period_end, name, value, due_date)
select id, '2026-10-07', '2026-11-03', name || '-projekt', 100, '2099-01-01' from ids where name <> 'admin';
insert into public.reporting_appointments (owner_id, period_start, period_end, type, client_name, status, due_date)
select id, '2026-10-07', '2026-11-03', 'consulting', name || '-poradenstvi', 'scheduled', '2099-01-01' from ids where name = 'fc1';

create function pg_temp.visible(p_who text, p_table text) returns text language plpgsql as $$
declare res text;
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(p_who)::text, true);
  set local role authenticated;
  execute format($f$select coalesce(string_agg(%1$s, ',' order by %1$s), '') from (select regexp_replace(%2$s, '-.*$', '') as n from public.%3$I) s$f$, 'n', case p_table when 'reporting_profiles' then 'name' when 'reporting_appointments' then 'client_name' else 'name' end, p_table) into res;
  reset role;
  return res;
end $$;
grant execute on function pg_temp.visible(text, text) to public;

create function pg_temp.expect(p_label text, p_actual text, p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then raise exception 'SELHALO %: čekáno [%], je [%]', p_label, p_expected, p_actual; end if;
end $$;

create function pg_temp.fails(p_label text, p_sql text, p_who text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(p_who)::text, true);
  set local role authenticated;
  begin
    execute p_sql;
    reset role;
    raise exception 'SELHALO %: příkaz měl být odmítnut', p_label;
  exception when others then
    reset role;
    if sqlerrm like 'SELHALO%' then raise; end if;
  end;
end $$;

-- 1) Stará pravidla (strom vypnutý): manažer vidí všechny, uživatel jen sebe.
select pg_temp.expect('off: tm1 vidí všechny projekty', pg_temp.visible('tm1','reporting_projects'), 'am,fc1,fc2,gd,newbie,tm1,tm2');
select pg_temp.expect('off: fc1 vidí jen sebe', pg_temp.visible('fc1','reporting_projects'), 'fc1');

select public.reporting_admin_set_tree_visibility(true) from (select set_config('request.jwt.claim.sub', pg_temp.uid('admin')::text, true)) x, (select set_config('role','authenticated',true)) y;
reset role;
select pg_temp.expect('strom zapnut', public.reporting_tree_enabled()::text, 'true');

-- 2) Viditelnost podle stromu.
select pg_temp.expect('fc1', pg_temp.visible('fc1','reporting_projects'), 'fc1');
select pg_temp.expect('tm1', pg_temp.visible('tm1','reporting_projects'), 'fc1,tm1');
select pg_temp.expect('tm2', pg_temp.visible('tm2','reporting_projects'), 'fc2,tm2');
select pg_temp.expect('am', pg_temp.visible('am','reporting_projects'), 'am,fc1,fc2,tm1,tm2');
select pg_temp.expect('gd', pg_temp.visible('gd','reporting_projects'), 'am,fc1,fc2,gd,tm1,tm2');
select pg_temp.expect('nepřiřazený', pg_temp.visible('newbie','reporting_projects'), 'newbie');
select pg_temp.expect('správce vidí vše', pg_temp.visible('admin','reporting_projects'), 'am,fc1,fc2,gd,newbie,tm1,tm2');
select pg_temp.expect('termíny tm1', pg_temp.visible('tm1','reporting_appointments'), 'fc1');
select pg_temp.expect('termíny tm2', pg_temp.visible('tm2','reporting_appointments'), '');
select pg_temp.expect('profily tm1', pg_temp.visible('tm1','reporting_profiles'), 'fc1,tm1');
select pg_temp.expect('profily fc1', pg_temp.visible('fc1','reporting_profiles'), 'fc1');

-- 3) Úpravy přes funkce: v rámci větve ano, mimo ne.
create function pg_temp.pid(p_who text) returns uuid language sql as $$ select id from public.reporting_projects where owner_id = pg_temp.uid(p_who) limit 1 $$;
select pg_temp.fails('tm1 upravuje projekt fc2 (cizí větev)',
  format($q$select public.reporting_update_project(%L,'x','',1,null,null,'active','new','',null)$q$, pg_temp.pid('fc2')), 'tm1');
select pg_temp.fails('fc1 upravuje projekt tm1 (nadřízený)',
  format($q$select public.reporting_update_project(%L,'x','',1,null,null,'active','new','',null)$q$, pg_temp.pid('tm1')), 'fc1');
select pg_temp.fails('newbie upravuje projekt fc1',
  format($q$select public.reporting_update_project(%L,'x','',1,null,null,'active','new','',null)$q$, pg_temp.pid('fc1')), 'newbie');
select pg_temp.fails('tm1 maže projekt fc2',
  format($q$select public.reporting_delete_item(%L,'project')$q$, pg_temp.pid('fc2')), 'tm1');
select pg_temp.fails('tm1 předá projekt fc1 do cizí větve (fc2)',
  format($q$select public.reporting_update_project(%L,'x','',1,null,null,'active','new','',%L)$q$, pg_temp.pid('fc1'), pg_temp.uid('fc2')), 'tm1');
select pg_temp.fails('fc1 předává vlastní projekt někomu jinému (není vedoucí)',
  format($q$select public.reporting_update_project(%L,'x','',1,null,null,'active','new','',%L)$q$, pg_temp.pid('fc1'), pg_temp.uid('tm1')), 'fc1');

do $$ begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid('tm1')::text, true);
  set local role authenticated;
  perform public.reporting_update_project(pg_temp.pid('fc1'), 'upraveno', '', 150, null, null, 'active', 'new', '', null);
  perform public.reporting_update_project(pg_temp.pid('fc1'), 'upraveno', '', 150, null, null, 'active', 'new', '', pg_temp.uid('tm1'));
  reset role;
  if (select owner_id from public.reporting_projects where id = pg_temp.pid('tm1') limit 1) is null then raise exception 'SELHALO'; end if;
end $$;
select pg_temp.expect('tm1 upravil a předal projekt fc1', (select count(*)::text from public.reporting_projects where name = 'upraveno' and owner_id = pg_temp.uid('tm1')), '1');

-- 4) Přiřazování ve Správě.
select pg_temp.fails('nesprávce přiřazuje nadřízeného', format($q$select public.reporting_admin_set_manager(%L,%L)$q$, pg_temp.uid('newbie'), pg_temp.uid('tm1')), 'tm1');
select pg_temp.fails('nadřízený s nižší pozicí', format($q$select public.reporting_admin_set_manager(%L,%L)$q$, pg_temp.uid('am'), pg_temp.uid('tm1')), 'admin');
select pg_temp.fails('nadřízený se stejnou pozicí', format($q$select public.reporting_admin_set_manager(%L,%L)$q$, pg_temp.uid('tm1'), pg_temp.uid('tm2')), 'admin');
select pg_temp.fails('nadřízený bez role manažer', format($q$select public.reporting_admin_set_manager(%L,%L)$q$, pg_temp.uid('newbie'), pg_temp.uid('fc1')), 'admin');
select pg_temp.fails('sám sobě', format($q$select public.reporting_admin_set_manager(%L,%L)$q$, pg_temp.uid('tm1'), pg_temp.uid('tm1')), 'admin');
do $$ begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid('admin')::text, true);
  set local role authenticated;
  perform public.reporting_admin_set_manager(pg_temp.uid('newbie'), pg_temp.uid('tm2'));
  reset role;
end $$;
select pg_temp.expect('po přiřazení vidí tm2 i newbie', pg_temp.visible('tm2','reporting_projects'), 'fc2,newbie,tm2');
select pg_temp.expect('am vidí i newbie přes tm2', pg_temp.visible('am','reporting_projects'), 'am,fc2,newbie,tm1,tm2,upraveno');

-- Roadmapa nováčků: záznam bez účtu, viditelný pro zakladatele a jeho nadřízené; po registraci se spojí s účtem.
create function pg_temp.nc_insert(p_who text, p_name text, p_email text) returns text language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(p_who)::text, true);
  set local role authenticated;
  begin
    insert into public.reporting_newcomers(owner_id, name, email) values (pg_temp.uid(p_who), p_name, p_email);
    reset role; return 'ok';
  exception when others then reset role; return 'zamítnuto';
  end;
end $$;
grant execute on function pg_temp.nc_insert(text, text, text) to public;
create function pg_temp.nc_see(p_who text) returns text language plpgsql as $$
declare res text;
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(p_who)::text, true);
  set local role authenticated;
  select coalesce(string_agg(name, ',' order by name), '') into res from public.reporting_newcomers;
  reset role; return res;
end $$;
grant execute on function pg_temp.nc_see(text) to public;
create function pg_temp.nc_update(p_who text, p_name text) returns int language plpgsql as $$
declare n int;
begin
  perform set_config('request.jwt.claim.sub', pg_temp.uid(p_who)::text, true);
  set local role authenticated;
  update public.reporting_newcomers set bu = 77 where name = p_name;
  get diagnostics n = row_count;
  reset role; return n;
end $$;
grant execute on function pg_temp.nc_update(text, text) to public;

select pg_temp.expect('tm2 založí nováčka', pg_temp.nc_insert('tm2','Jan Novak',null), 'ok');
select pg_temp.expect('běžný uživatel nezaloží', pg_temp.nc_insert('fc1','Petr Cizi',null), 'zamítnuto');
select pg_temp.expect('tm1 založí svého nováčka', (select case when pg_temp.nc_insert('tm1','X','x@gfsgroup.cz')='ok' then 'ok' else 'zamítnuto' end), 'ok');
select pg_temp.expect('tm2 nováčka vidí', pg_temp.nc_see('tm2'), 'Jan Novak');
select pg_temp.expect('am nad tm2 ho vidí, tm1 jen svého', pg_temp.nc_see('am'), 'Jan Novak,X');
select pg_temp.expect('tm1 cizího nevidí', pg_temp.nc_see('tm1'), 'X');
select pg_temp.expect('fc1 nevidí nic', pg_temp.nc_see('fc1'), '');
select pg_temp.expect('tm1 cizího nenaupraví', pg_temp.nc_update('tm1','Jan Novak')::text, '0');
select pg_temp.expect('am nad tm2 upraví', pg_temp.nc_update('am','Jan Novak')::text, '1');
-- registrace: účet s e-mailem nováčka se zařadí pod zakládajícího manažera
insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000000aa', 'jan@gfsgroup.cz');
insert into public.reporting_profiles(id, email, name, position, role, status) values ('00000000-0000-0000-0000-0000000000aa','jan@gfsgroup.cz','Jan Novak','T','user','active');
update public.reporting_newcomers set email = 'jan@gfsgroup.cz' where name = 'Jan Novak';
select pg_temp.expect('po e-mailu je Jan pod tm2', (select manager_id::text from public.reporting_profiles where email='jan@gfsgroup.cz'), pg_temp.uid('tm2')::text);
select pg_temp.expect('nováček je spojený s účtem', (select (claimed_user_id is not null)::text from public.reporting_newcomers where name='Jan Novak'), 'true');
\echo OK: roadmapa nováčků

rollback;
\echo OK: pravidla viditelnosti podle stromu platí
