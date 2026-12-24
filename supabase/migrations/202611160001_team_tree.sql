-- Strom týmů: každý člověk může mít nadřízeného (manager_id) a viditelnost dat
-- se řídí stromem: každý vidí sebe a všechny pod sebou, správce vidí všechno.
--
-- Nasazení je bezpečné ve dvou krocích. Tahle migrace pravidla jen PŘIPRAVÍ;
-- dokud je reporting_settings.tree_visibility = 'off', chová se všechno jako
-- dosud (manažer vidí všechny). Po přiřazení lidí ve Správě se zapne přepínačem
-- ve Správě (nebo reporting_admin_set_tree_visibility(true)) a lze ho vrátit.
begin;

create table if not exists public.reporting_settings (
  key text primary key,
  value text not null
);
alter table public.reporting_settings enable row level security;
insert into public.reporting_settings (key, value) values ('tree_visibility', 'off')
on conflict (key) do nothing;

alter table public.reporting_profiles
  add column if not exists manager_id uuid references public.reporting_profiles(id) on delete set null;
do $$ begin
  alter table public.reporting_profiles
    add constraint reporting_profiles_manager_not_self check (manager_id is null or manager_id <> id);
exception when duplicate_object then null; end $$;
create index if not exists reporting_profiles_manager_idx on public.reporting_profiles (manager_id);

create or replace function public.reporting_tree_enabled()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select value = 'on' from public.reporting_settings where key = 'tree_visibility'), false);
$$;

create or replace function public.reporting_position_rank(p_position text)
returns integer language sql immutable set search_path = '' as $$
  select array_position(array['T','FC','FS','HFC','TM','AM','AD','RD','GD','P','GA1','GA2','GA3','GA4','GA5'], upper(p_position));
$$;

-- Všichni podřízení. UNION nad ID ukončí průchod i při chybných datech.
create or replace function public.reporting_subordinate_ids(p_user uuid)
returns setof uuid language sql stable security definer set search_path = '' as $$
  with recursive tree(id) as (
    select p_user
    union
    select c.id from public.reporting_profiles c join tree t on c.manager_id = t.id
  )
  select id from tree where id <> p_user;
$$;

create or replace function public.reporting_my_line_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  select p.id from public.reporting_profiles p where p.id = auth.uid() and p.status = 'active'
  union
  select s from public.reporting_profiles p, public.reporting_subordinate_ids(p.id) s
  where p.id = auth.uid() and p.status = 'active' and public.reporting_tree_enabled();
$$;

-- Rozsah čtení není oprávnění k úpravám.
create or replace function public.reporting_visible_owner_ids()
returns setof uuid language sql stable security definer set search_path = '' as $$
  with me as (
    select p.id, p.role, p.position from public.reporting_profiles p where p.id = auth.uid() and p.status = 'active'
  )
  select id from me
  union
  select p.id from public.reporting_profiles p, me where me.role = 'admin'
  union
  select p.id from public.reporting_profiles p, me where me.role = 'manager' and not public.reporting_tree_enabled()
  union
  select p.id from public.reporting_profiles p, me where public.reporting_tree_enabled()
    and public.reporting_position_rank(me.position) >= public.reporting_position_rank('TM')
  union
  select public.reporting_my_line_ids();
$$;

create or replace function public.reporting_can_access(p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
    and p_owner is not null
    and exists (
      select 1 from public.reporting_profiles me where me.id = auth.uid() and me.status = 'active'
      and (p_owner = me.id or me.role = 'admin' or (me.role = 'manager'
        and (not public.reporting_tree_enabled() or p_owner in (select public.reporting_my_line_ids()))))
    );
$$;

-- Vedoucí: smí přiřazovat práci jiným. Správce vždy, manažer když má podřízené
-- (dokud strom není zapnutý, platí dosavadní "manažer = vedoucí").
create or replace function public.reporting_is_leader()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.reporting_profiles me
    where me.id = auth.uid() and me.status = 'active'
      and (me.role = 'admin'
        or (me.role = 'manager' and (not public.reporting_tree_enabled()
          or exists (select 1 from public.reporting_profiles c where c.manager_id = me.id))))
  );
$$;

create or replace function public.reporting_admin_set_manager(p_user_id uuid, p_manager_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  member public.reporting_profiles;
  boss public.reporting_profiles;
begin
  if not public.reporting_is_admin() then raise exception 'Přístup jen pro správce'; end if;
  perform pg_advisory_xact_lock(27061211);
  select * into member from public.reporting_profiles where id = p_user_id;
  if member.id is null then raise exception 'Uživatel nebyl nalezen'; end if;
  if public.reporting_is_master_email(member.email) then raise exception 'Technický účet správce nelze měnit'; end if;
  if member.manager_id is not distinct from p_manager_id then return; end if;
  if p_manager_id is not null then
    if p_manager_id = p_user_id then raise exception 'Nikdo nemůže být sám sobě nadřízený'; end if;
    select * into boss from public.reporting_profiles where id = p_manager_id;
    if boss.id is null or boss.status <> 'active' then raise exception 'Nadřízený nebyl nalezen nebo není aktivní'; end if;
    if p_manager_id in (select public.reporting_subordinate_ids(p_user_id)) then
      raise exception 'Přiřazení by vytvořilo kruh ve stromu';
    end if;
  end if;
  update public.reporting_profiles set manager_id = p_manager_id, updated_at = now() where id = p_user_id;
end;
$$;

create or replace function public.reporting_admin_update_team_profile(
  p_user_id uuid, p_name text, p_position text, p_role public.reporting_role,
  p_status public.reporting_account_status, p_set_manager boolean, p_manager_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.reporting_is_admin() then raise exception 'Přístup jen pro správce'; end if;
  perform pg_advisory_xact_lock(27061211);
  perform public.reporting_admin_update_profile(p_user_id, p_name, p_position, p_role, p_status);
  if p_set_manager then
    perform public.reporting_admin_set_manager(p_user_id, p_manager_id);
  end if;
end;
$$;
revoke all on function public.reporting_admin_update_team_profile(uuid,text,text,public.reporting_role,public.reporting_account_status,boolean,uuid) from public, anon;
grant execute on function public.reporting_admin_update_team_profile(uuid,text,text,public.reporting_role,public.reporting_account_status,boolean,uuid) to authenticated;

create or replace function public.reporting_admin_set_tree_visibility(p_enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.reporting_is_admin() then raise exception 'Přístup jen pro správce'; end if;
  insert into public.reporting_settings (key, value) values ('tree_visibility', case when p_enabled then 'on' else 'off' end)
  on conflict (key) do update set value = excluded.value;
end;
$$;

revoke all on function public.reporting_admin_set_manager(uuid, uuid) from public, anon;
revoke all on function public.reporting_admin_set_tree_visibility(boolean) from public, anon;
revoke all on function public.reporting_subordinate_ids(uuid) from public, anon;
revoke all on function public.reporting_visible_owner_ids() from public, anon;
revoke all on function public.reporting_can_access(uuid) from public, anon;
revoke all on function public.reporting_is_leader() from public, anon;
revoke all on function public.reporting_tree_enabled() from public, anon;
grant execute on function public.reporting_admin_set_manager(uuid, uuid) to authenticated;
grant execute on function public.reporting_admin_set_tree_visibility(boolean) to authenticated;
revoke all on function public.reporting_my_line_ids() from public, anon;
grant execute on function public.reporting_my_line_ids() to authenticated;
grant execute on function public.reporting_visible_owner_ids() to authenticated;
grant execute on function public.reporting_can_access(uuid) to authenticated;
grant execute on function public.reporting_is_leader() to authenticated;
grant execute on function public.reporting_tree_enabled() to authenticated;

-- Čtení a úpravy podle stromu (uncorrelated subselect se vyhodnotí jen jednou).
drop policy if exists reporting_profiles_select on public.reporting_profiles;
create policy reporting_profiles_select on public.reporting_profiles
  for select to authenticated
  using (
    id = auth.uid()
    or (not public.reporting_is_master_email(email) and id in (select public.reporting_visible_owner_ids()))
  );

drop policy if exists reporting_reports_select on public.reporting_reports;
create policy reporting_reports_select on public.reporting_reports
  for select to authenticated
  using (deleted_at is null and user_id in (select public.reporting_visible_owner_ids()));
drop policy if exists reporting_reports_update on public.reporting_reports;
create policy reporting_reports_update on public.reporting_reports
  for update to authenticated
  using (deleted_at is null and public.reporting_can_access(user_id))
  with check (public.reporting_can_access(user_id));

drop policy if exists reporting_projects_select on public.reporting_projects;
create policy reporting_projects_select on public.reporting_projects
  for select to authenticated
  using (deleted_at is null and owner_id in (select public.reporting_visible_owner_ids()));
drop policy if exists reporting_projects_update on public.reporting_projects;
create policy reporting_projects_update on public.reporting_projects
  for update to authenticated
  using (deleted_at is null and public.reporting_can_access(owner_id))
  with check (public.reporting_can_access(owner_id));

drop policy if exists reporting_appointments_select on public.reporting_appointments;
create policy reporting_appointments_select on public.reporting_appointments
  for select to authenticated
  using (deleted_at is null and owner_id in (select public.reporting_visible_owner_ids()));
drop policy if exists reporting_appointments_update on public.reporting_appointments;
create policy reporting_appointments_update on public.reporting_appointments
  for update to authenticated
  using (deleted_at is null and public.reporting_can_access(owner_id))
  with check (public.reporting_can_access(owner_id));

-- Funkce níže jsou beze změny logiky, jen místo "manažer smí všechno"
-- kontrolují, zda smí uživatel přistupovat ke konkrétnímu člověku.
-- reporting_delete_item (původně 202609220003_enable_introductory_conversations.sql)
create or replace function public.reporting_delete_item(p_item_id uuid, p_item_type text)
returns boolean
language plpgsql
security definer
set search_path = ''
set row_security = off
as $$
declare
  target_owner uuid;
  target_report uuid;
  is_carryover boolean;
begin
  if auth.uid() is null then raise exception 'Nepřihlášený uživatel'; end if;
  if p_item_type = 'project' then
    select owner_id, source_report_id, previous_project_id is not null
    into target_owner, target_report, is_carryover
    from public.reporting_projects
    where id = p_item_id and deleted_at is null;
    if target_owner is null then return false; end if;
    if is_carryover then raise exception 'Přepad nelze smazat'; end if;
    if not public.reporting_can_access(target_owner) then raise exception 'Tuto položku nemůžeš smazat'; end if;
    update public.reporting_projects set deleted_at = now(), updated_at = now() where id = p_item_id;
  elsif p_item_type in ('analysis', 'consulting', 'intro') then
    select owner_id, report_id into target_owner, target_report
    from public.reporting_appointments
    where id = p_item_id and deleted_at is null and type::text = p_item_type;
    if target_owner is null then return false; end if;
    if not public.reporting_can_access(target_owner) then raise exception 'Tuto položku nemůžeš smazat'; end if;
    update public.reporting_appointments set deleted_at = now(), updated_at = now() where id = p_item_id;
  else
    raise exception 'Neplatný typ položky';
  end if;

  insert into public.reporting_sheet_deletions(action, target_id)
  values ('item', p_item_id)
  on conflict (action, target_id) do nothing;

  if target_report is not null then
    update public.reporting_reports set sync_status = 'pending', sync_error = null, updated_at = now()
    where id = target_report and deleted_at is null;
  end if;
  return true;
end;
$$;


-- reporting_complete_sheet_deletion (původně 202609080004_sheet_deletion_queue.sql)
create or replace function public.reporting_complete_sheet_deletion(p_action text, p_target_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare target_owner uuid;
begin
  if auth.uid() is null or p_action not in ('item', 'report') then raise exception 'Neplatný požadavek'; end if;
  if p_action = 'report' then
    select user_id into target_owner from public.reporting_reports where id = p_target_id;
    if target_owner is null or (target_owner <> auth.uid() and not public.reporting_is_admin()) then raise exception 'Přístup zamítnut'; end if;
  else
    select owner_id into target_owner from public.reporting_projects where id = p_target_id;
    if target_owner is null then select owner_id into target_owner from public.reporting_appointments where id = p_target_id; end if;
    if target_owner is null or (not public.reporting_can_access(target_owner)) then raise exception 'Přístup zamítnut'; end if;
  end if;
  update public.reporting_sheet_deletions
  set completed_at = now()
  where action = p_action and target_id = p_target_id and completed_at is null;
  return true;
end;
$$;



-- reporting_move_project_process_stage (původně 202609220002_project_time_and_manager_reassignment.sql)
create or replace function public.reporting_move_project_process_stage(
  p_project_id uuid,
  p_target_stage text
)
returns public.reporting_projects
language plpgsql
security definer
set search_path = ''
set row_security = off
as $$
declare
  project_row public.reporting_projects;
  result public.reporting_projects;
begin
  if auth.uid() is null then raise exception 'Nepřihlášený uživatel'; end if;
  if p_target_stage not in ('project', 'analysis', 'consulting') then raise exception 'Neplatná procesní fáze'; end if;

  select * into project_row from public.reporting_projects
  where id = p_project_id and deleted_at is null for update;
  if project_row.id is null then raise exception 'Projekt nebyl nalezen'; end if;
  if not public.reporting_can_access(project_row.owner_id) then raise exception 'K tomuto projektu nemáš přístup'; end if;
  if project_row.state <> 'active' then raise exception 'Dokončený nebo zrušený projekt nelze posouvat'; end if;
  if project_row.process_stage = p_target_stage::public.reporting_process_stage then return project_row; end if;
  if not public.reporting_is_admin() and not (
    (project_row.process_stage = 'project' and p_target_stage = 'analysis') or
    (project_row.process_stage = 'analysis' and p_target_stage = 'consulting')
  ) then raise exception 'Projekt lze posunout pouze o jeden krok vpřed'; end if;

  update public.reporting_projects
  set process_stage = p_target_stage::public.reporting_process_stage,
      due_time = case when p_target_stage = 'consulting' then project_row.due_time else null end,
      moved_to_analysis_at = case when p_target_stage = 'analysis' then coalesce(project_row.moved_to_analysis_at, now()) else project_row.moved_to_analysis_at end,
      moved_to_consulting_at = case when p_target_stage = 'consulting' then coalesce(project_row.moved_to_consulting_at, now()) else project_row.moved_to_consulting_at end,
      updated_at = now()
  where id = p_project_id
  returning * into result;
  return result;
end;
$$;


-- reporting_move_analysis_to_consulting (původně 202609120001_move_analysis_to_consulting.sql)
create or replace function public.reporting_move_analysis_to_consulting(p_appointment_id uuid)
returns public.reporting_appointments
language plpgsql security definer set search_path = '' as $$
declare row public.reporting_appointments; result public.reporting_appointments;
begin
  if auth.uid() is null then raise exception 'Nepřihlášený uživatel'; end if;
  select * into row from public.reporting_appointments where id = p_appointment_id and deleted_at is null for update;
  if row.id is null or row.type <> 'analysis' then raise exception 'Analýza nebyla nalezena'; end if;
  if not public.reporting_can_access(row.owner_id) then raise exception 'K této analýze nemáš přístup'; end if;
  update public.reporting_appointments set type = 'consulting', updated_at = now() where id = row.id returning * into result;
  if row.report_id is not null then update public.reporting_reports set sync_status = 'pending', sync_error = null, updated_at = now() where id = row.report_id; end if;
  return result;
end;
$$;

-- reporting_update_appointment (původně 202610180001_intro_outcome.sql)
create or replace function public.reporting_update_appointment(
  p_appointment_id uuid,
  p_client_name text,
  p_description text,
  p_value_bu numeric,
  p_due_date date,
  p_due_time time,
  p_status text,
  p_note text,
  p_owner_id uuid
)
returns public.reporting_appointments
language plpgsql
security definer
set search_path = ''
set row_security = off
as $$
declare
  row public.reporting_appointments;
  result public.reporting_appointments;
  target_owner uuid;
begin
  if auth.uid() is null then raise exception 'Nepřihlášený uživatel'; end if;
  select * into row from public.reporting_appointments where id = p_appointment_id and deleted_at is null for update;
  if row.id is null then raise exception 'Termín nebyl nalezen'; end if;
  if not public.reporting_can_access(row.owner_id) then raise exception 'K tomuto termínu nemáš přístup'; end if;
  if p_status not in ('scheduled','done','cancelled') then raise exception 'Neplatný stav termínu'; end if;
  if row.type = 'analysis' and p_value_bu is not null then raise exception 'Analýzy nemají objem v BU'; end if;
  if row.type = 'intro' then
    if p_value_bu is not null then raise exception 'Úvodní rozhovor nemá objem v BU'; end if;
    if coalesce(p_description, '') <> '' then raise exception 'Úvodní rozhovor nemá téma'; end if;
    if p_due_date is null or p_due_time is null then raise exception 'Úvodní rozhovor musí mít datum a čas'; end if;
  end if;
  if p_value_bu is not null and p_value_bu < 0 then raise exception 'Objem nemůže být záporný'; end if;

  target_owner := coalesce(p_owner_id, row.owner_id);
  if target_owner <> row.owner_id then
    if not (public.reporting_is_leader() and public.reporting_can_access(row.owner_id) and public.reporting_can_access(target_owner)) then raise exception 'Řešitele může změnit jen nadřízený'; end if;
    perform public.reporting_assert_assignable_owner(target_owner);
  end if;

  update public.reporting_appointments
  set owner_id = target_owner,
      client_name = left(trim(p_client_name),120),
      description = case when row.type = 'intro' then '' else left(coalesce(p_description,''),500) end,
      value_bu = case when row.type = 'consulting' then p_value_bu else null end,
      due_date = p_due_date,
      due_time = p_due_time,
      status = p_status::public.reporting_appointment_status,
      note = left(coalesce(p_note,''),500),
      updated_at = now()
  where id = row.id
  returning * into result;
  if row.report_id is not null then
    update public.reporting_reports set sync_status = 'pending', sync_error = null, updated_at = now()
    where id = row.report_id;
  end if;
  return result;
end;
$$;


-- reporting_convert_analysis_to_consulting (původně 202609220002_project_time_and_manager_reassignment.sql)
create or replace function public.reporting_convert_analysis_to_consulting(
  p_appointment_id uuid, p_client_name text, p_description text, p_value_bu numeric,
  p_due_date date, p_due_time time, p_status text, p_note text, p_owner_id uuid
)
returns public.reporting_appointments
language plpgsql security definer set search_path = '' set row_security = off
as $$
declare row public.reporting_appointments; result public.reporting_appointments; target_owner uuid;
begin
  if auth.uid() is null then raise exception 'Nepřihlášený uživatel'; end if;
  select * into row from public.reporting_appointments where id = p_appointment_id and deleted_at is null for update;
  if row.id is null or row.type <> 'analysis' then raise exception 'Analýza nebyla nalezena'; end if;
  if not public.reporting_can_access(row.owner_id) then raise exception 'K této analýze nemáš přístup'; end if;
  if p_status not in ('scheduled','done','cancelled') then raise exception 'Neplatný stav termínu'; end if;
  if p_value_bu is not null and p_value_bu < 0 then raise exception 'Objem nemůže být záporný'; end if;
  target_owner := coalesce(p_owner_id, row.owner_id);
  if target_owner <> row.owner_id then
    if not (public.reporting_is_leader() and public.reporting_can_access(row.owner_id) and public.reporting_can_access(target_owner)) then raise exception 'Řešitele může změnit jen nadřízený'; end if;
    perform public.reporting_assert_assignable_owner(target_owner);
  end if;
  update public.reporting_appointments
  set type = 'consulting', owner_id = target_owner, client_name = left(trim(p_client_name),120),
      description = left(coalesce(p_description,''),500), value_bu = p_value_bu,
      due_date = p_due_date, due_time = p_due_time, status = p_status::public.reporting_appointment_status,
      note = left(coalesce(p_note,''),500), updated_at = now()
  where id = row.id returning * into result;
  if row.report_id is not null then update public.reporting_reports set sync_status = 'pending', sync_error = null, updated_at = now() where id = row.report_id; end if;
  return result;
end;
$$;


-- reporting_update_project (původně 202609220002_project_time_and_manager_reassignment.sql)
create or replace function public.reporting_update_project(
  p_project_id uuid,
  p_name text,
  p_description text,
  p_value numeric,
  p_due_date date,
  p_due_time time,
  p_state text,
  p_phase text,
  p_note text,
  p_owner_id uuid
)
returns public.reporting_projects
language plpgsql
security definer
set search_path = ''
set row_security = off
as $$
declare
  row public.reporting_projects;
  result public.reporting_projects;
  target_owner uuid;
begin
  if auth.uid() is null then raise exception 'Nepřihlášený uživatel'; end if;
  select * into row from public.reporting_projects where id = p_project_id and deleted_at is null for update;
  if row.id is null then raise exception 'Projekt nebyl nalezen'; end if;
  if not public.reporting_can_access(row.owner_id) then raise exception 'K tomuto projektu nemáš přístup'; end if;
  if length(trim(coalesce(p_name, ''))) = 0 then raise exception 'Název projektu je povinný'; end if;
  if p_state not in ('active', 'completed', 'cancelled') then raise exception 'Neplatný stav projektu'; end if;
  if p_phase not in ('new', 'contact', 'analysis', 'offer', 'signature', 'processing') then raise exception 'Neplatná fáze projektu'; end if;
  if p_value is not null and p_value < 0 then raise exception 'Objem nemůže být záporný'; end if;
  if p_state = 'cancelled' and length(trim(coalesce(p_note, ''))) < 3 then raise exception 'Důvod zrušení musí mít alespoň 3 znaky'; end if;
  if p_due_time is not null and row.process_stage <> 'consulting' then raise exception 'Čas lze nastavit pouze u Poradenství'; end if;

  target_owner := coalesce(p_owner_id, row.owner_id);
  if target_owner <> row.owner_id then
    if not (public.reporting_is_leader() and public.reporting_can_access(row.owner_id) and public.reporting_can_access(target_owner)) then raise exception 'Řešitele může změnit jen nadřízený'; end if;
    perform public.reporting_assert_assignable_owner(target_owner);
  end if;

  update public.reporting_projects
  set owner_id = target_owner,
      name = left(trim(p_name), 120),
      description = left(coalesce(p_description, ''), 500),
      value = p_value,
      state = p_state::public.reporting_project_state,
      phase = p_phase::public.reporting_project_phase,
      due_date = p_due_date,
      due_time = case when row.process_stage = 'consulting' then p_due_time else null end,
      cancellation_reason = case when p_state = 'cancelled' then left(trim(p_note), 500) else null end,
      updated_at = now()
  where id = row.id
  returning * into result;

  if row.source_report_id is not null then
    update public.reporting_reports set sync_status = 'pending', sync_error = null, updated_at = now()
    where id = row.source_report_id and deleted_at is null;
  end if;
  return result;
end;
$$;

notify pgrst, 'reload schema';

commit;
