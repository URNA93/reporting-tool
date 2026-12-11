-- Roadmapa pro úplné nováčky. Kdo se zaregistruje sám firemním e-mailem, vidí jen
-- roadmapu (onboarding_only). Existující účty zůstávají s plným přístupem; správce
-- nováčkovi otevře celou aplikaci ve Správě. Postup v roadmapě se ukládá k účtu.
begin;

alter table public.reporting_profiles
  add column if not exists onboarding_only boolean not null default false;

create table if not exists public.reporting_roadmap_progress (
  user_id uuid primary key references public.reporting_profiles(id) on delete cascade,
  ticks jsonb not null default '{}'::jsonb,
  bu integer not null default 0 check (bu >= 0 and bu <= 100000),
  updated_at timestamptz not null default now(),
  constraint reporting_roadmap_ticks_object check (jsonb_typeof(ticks) = 'object' and pg_column_size(ticks) <= 4096)
);
alter table public.reporting_roadmap_progress enable row level security;
drop policy if exists reporting_roadmap_own on public.reporting_roadmap_progress;
create policy reporting_roadmap_own on public.reporting_roadmap_progress
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());
grant select, insert, update on public.reporting_roadmap_progress to authenticated;

create or replace function public.reporting_admin_set_onboarding_only(p_user_id uuid, p_value boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.reporting_is_admin() then raise exception 'Přístup jen pro správce'; end if;
  update public.reporting_profiles set onboarding_only = p_value, updated_at = now() where id = p_user_id;
end;
$$;
revoke all on function public.reporting_admin_set_onboarding_only(uuid, boolean) from public, anon;
grant execute on function public.reporting_admin_set_onboarding_only(uuid, boolean) to authenticated;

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

  -- Kdo se zaregistruje sám (bez pozvánky), je nováček: vidí jen roadmapu,
  -- dokud mu správce neotevře celou aplikaci.
  insert into public.reporting_profiles(id, email, name, position, role, requires_password_setup, onboarding_only)
  values (new.id, lower(new.email), user_name, user_position, user_role, invitation.id is not null, (invitation.id is null and not is_master))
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
  insert into public.reporting_profiles(id, email, name, position, role, onboarding_only)
  values (
    auth.uid(), jwt_email,
    case when is_master then 'Systémový správce' else left(trim(p_name), 80) end,
    case when is_master then 'T' else upper(p_position) end,
    case when is_master then 'admin'::public.reporting_role else 'user'::public.reporting_role end,
    not is_master
  )
  on conflict (id) do update set
    email = excluded.email,
    name = case when is_master then excluded.name when length(trim(public.reporting_profiles.name)) = 0 then excluded.name else public.reporting_profiles.name end,
    role = case when is_master then 'admin'::public.reporting_role else public.reporting_profiles.role end,
    status = case when is_master then 'active'::public.reporting_account_status else public.reporting_profiles.status end,
    updated_at = now()
  returning * into result;
  return result;
end;
$$;




notify pgrst, 'reload schema';

commit;
