-- Roadmapa nováčků. Nováček je člověk ve struktuře pod manažerem, který ještě nemá účet:
-- manažer ho založí podle jména, odklikává s ním roadmapu a e-mail doplní, až ho má.
-- Po registraci se záznam spojí s účtem a ten se zařadí pod stejného manažera.
begin;

create table if not exists public.reporting_newcomers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.reporting_profiles(id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 80),
  email text check (email is null or (length(email) <= 254 and email = lower(email) and position('@' in email) > 1)),
  ticks jsonb not null default '{}'::jsonb,
  bu integer not null default 0 check (bu >= 0 and bu <= 100000),
  claimed_user_id uuid references public.reporting_profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint reporting_newcomers_ticks_object check (jsonb_typeof(ticks) = 'object' and pg_column_size(ticks) <= 4096)
);
create unique index if not exists reporting_newcomers_email_key on public.reporting_newcomers (email) where email is not null;
create index if not exists reporting_newcomers_owner_idx on public.reporting_newcomers (owner_id);
alter table public.reporting_newcomers enable row level security;

drop policy if exists reporting_newcomers_select on public.reporting_newcomers;
drop policy if exists reporting_newcomers_insert on public.reporting_newcomers;
drop policy if exists reporting_newcomers_update on public.reporting_newcomers;
drop policy if exists reporting_newcomers_delete on public.reporting_newcomers;
-- Vidí a upravuje je ten, kdo je založil, a jeho nadřízení podle stromu (správce všechny).
-- Zakládat a měnit smí jen manažer nebo správce.
create policy reporting_newcomers_select on public.reporting_newcomers
  for select to authenticated using (public.reporting_can_access(owner_id));
create policy reporting_newcomers_insert on public.reporting_newcomers
  for insert to authenticated with check (owner_id = auth.uid() and public.reporting_is_manager());
create policy reporting_newcomers_update on public.reporting_newcomers
  for update to authenticated using (public.reporting_can_access(owner_id) and public.reporting_is_manager())
  with check (public.reporting_can_access(owner_id) and public.reporting_is_manager());
create policy reporting_newcomers_delete on public.reporting_newcomers
  for delete to authenticated using (public.reporting_can_access(owner_id) and public.reporting_is_manager());
grant select, insert, update, delete on public.reporting_newcomers to authenticated;

-- Spojí nováčka s účtem podle e-mailu a zařadí účet pod manažera, který nováčka založil.
create or replace function public.reporting_link_newcomers(p_email text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  acct public.reporting_profiles%rowtype;
  nc public.reporting_newcomers%rowtype;
begin
  if p_email is null then return; end if;
  select * into acct from public.reporting_profiles where lower(email) = lower(p_email);
  if acct.id is null or acct.role <> 'user' then return; end if;
  for nc in select * from public.reporting_newcomers where email = lower(p_email) and claimed_user_id is null for update loop
    update public.reporting_newcomers set claimed_user_id = acct.id, updated_at = now() where id = nc.id;
    if acct.manager_id is null and nc.owner_id <> acct.id then
      update public.reporting_profiles set manager_id = nc.owner_id, updated_at = now() where id = acct.id;
      acct.manager_id := nc.owner_id;
    end if;
  end loop;
end;
$$;
revoke all on function public.reporting_link_newcomers(text) from public, anon, authenticated;

-- Doplní-li manažer e-mail nováčkovi, který už účet má, spojí se hned.
create or replace function public.reporting_newcomer_email_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is not null and new.claimed_user_id is null then
    perform public.reporting_link_newcomers(new.email);
  end if;
  return null;
end;
$$;
revoke all on function public.reporting_newcomer_email_changed() from public, anon, authenticated;
drop trigger if exists reporting_newcomers_link on public.reporting_newcomers;
create trigger reporting_newcomers_link after insert or update of email on public.reporting_newcomers
  for each row execute function public.reporting_newcomer_email_changed();

create or replace function public.reporting_handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  user_name text;
  user_position text;
  user_role public.reporting_role;
  token_text text;
  invitation public.reporting_invitations%rowtype;
  is_master boolean := public.reporting_is_master_email(new.email);
begin
  if not is_master and not public.reporting_is_company_email(new.email) then return new; end if;
  if not is_master and coalesce(new.raw_user_meta_data ->> 'app_source', '') <> 'gfs_reporting' then return new; end if;

  if is_master then
    user_name := 'Systémový správce';
    user_position := 'T';
    user_role := 'admin'::public.reporting_role;
  else
    token_text := coalesce(new.raw_user_meta_data ->> 'invitation_token', '');
    if token_text ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
      select * into invitation
      from public.reporting_invitations
      where invite_token = token_text::uuid
        and lower(email) = lower(new.email)
        and revoked_at is null
        and accepted_at is null
      for update;
    end if;

    if invitation.id is not null then
      user_name := invitation.name;
      user_position := invitation.position;
      user_role := invitation.role;
    else
      user_name := left(trim(coalesce(new.raw_user_meta_data ->> 'name', split_part(new.email, '@', 1))), 80);
      user_position := upper(coalesce(new.raw_user_meta_data ->> 'position', 'T'));
      if user_position not in ('T','FC','FS','HFC') then user_position := 'T'; end if;
      user_role := 'user'::public.reporting_role;
    end if;
  end if;

  insert into public.reporting_profiles(id, email, name, position, role, requires_password_setup)
  values (new.id, lower(new.email), user_name, user_position, user_role, invitation.id is not null)
  on conflict (id) do update set
    email = excluded.email,
    name = case when is_master then excluded.name else public.reporting_profiles.name end,
    position = case when is_master then excluded.position else public.reporting_profiles.position end,
    role = case when is_master then 'admin'::public.reporting_role else public.reporting_profiles.role end,
    status = case when is_master then 'active'::public.reporting_account_status else public.reporting_profiles.status end,
    requires_password_setup = case when is_master then false else public.reporting_profiles.requires_password_setup end,
    updated_at = now();

  if invitation.id is not null then
    update public.reporting_invitations set accepted_at = now() where id = invitation.id;
  end if;
  perform public.reporting_link_newcomers(new.email);
  return new;
end;
$$;




create or replace function public.reporting_claim_profile(p_name text, p_position text)
returns public.reporting_profiles
language plpgsql
security definer
set search_path = ''
as $$
declare
  jwt_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
  is_master boolean := public.reporting_is_master_email(jwt_email);
  result public.reporting_profiles;
begin
  if auth.uid() is null or (not is_master and not public.reporting_is_company_email(jwt_email)) then
    raise exception 'Tento účet nemá k aplikaci přístup';
  end if;
  if not is_master and upper(p_position) not in ('T','FC','FS','HFC') then
    raise exception 'Vyber platnou registrační pozici';
  end if;
  insert into public.reporting_profiles(id, email, name, position, role)
  values (
    auth.uid(), jwt_email,
    case when is_master then 'Systémový správce' else left(trim(p_name), 80) end,
    case when is_master then 'T' else upper(p_position) end,
    case when is_master then 'admin'::public.reporting_role else 'user'::public.reporting_role end
  )
  on conflict (id) do update set
    email = excluded.email,
    name = case when is_master then excluded.name when length(trim(public.reporting_profiles.name)) = 0 then excluded.name else public.reporting_profiles.name end,
    role = case when is_master then 'admin'::public.reporting_role else public.reporting_profiles.role end,
    status = case when is_master then 'active'::public.reporting_account_status else public.reporting_profiles.status end,
    updated_at = now()
  returning * into result;
  perform public.reporting_link_newcomers(jwt_email);
  return result;
end;
$$;




notify pgrst, 'reload schema';

commit;
