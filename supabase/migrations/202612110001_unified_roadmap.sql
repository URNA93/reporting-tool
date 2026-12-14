begin;

alter table public.reporting_profiles add column if not exists onboarding_only boolean not null default false;

create function public.reporting_onboarding_only()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select p.onboarding_only from public.reporting_profiles p where p.id = auth.uid()), false);
$$;
revoke all on function public.reporting_onboarding_only() from public, anon;
grant execute on function public.reporting_onboarding_only() to authenticated;

create function public.reporting_admin_set_onboarding_only(p_user_id uuid, p_value boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.reporting_is_admin() then raise exception 'Přístup jen pro správce'; end if;
  update public.reporting_profiles set onboarding_only = p_value, updated_at = now()
  where id = p_user_id and role = 'user' and not public.reporting_is_master_email(email);
  if not found then raise exception 'Omezit lze pouze běžný účet'; end if;
end;
$$;
revoke all on function public.reporting_admin_set_onboarding_only(uuid,boolean) from public, anon;
grant execute on function public.reporting_admin_set_onboarding_only(uuid,boolean) to authenticated;

-- RLS blokuje i přímé dotazy; trigger blokuje zápisy z privilegiovaných RPC.
create function public.reporting_require_full_account()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if public.reporting_onboarding_only() then raise exception 'Účet má přístup jen k roadmapě'; end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.reporting_require_full_account() from public, anon, authenticated;

do $$
declare tbl text;
begin
  foreach tbl in array array['reporting_reports','reporting_projects','reporting_appointments'] loop
    execute format('create policy reporting_full_account on public.%I as restrictive for all to authenticated
      using (not public.reporting_onboarding_only()) with check (not public.reporting_onboarding_only())', tbl);
    execute format('create trigger reporting_full_account before insert or update or delete on public.%I
      for each row execute function public.reporting_require_full_account()', tbl);
  end loop;
end;
$$;

create table public.reporting_newcomers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.reporting_profiles(id) on delete restrict,
  name text not null check (length(trim(name)) between 1 and 80),
  email text unique check (email is null or (length(email) <= 254 and email = lower(email) and strpos(email, '@') > 1)),
  ticks jsonb not null default '{}' check (jsonb_typeof(ticks) = 'object' and pg_column_size(ticks) <= 4096),
  bu integer not null default 0 check (bu between 0 and 100000),
  claimed_user_id uuid unique references public.reporting_profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index reporting_newcomers_owner_idx on public.reporting_newcomers(owner_id);
alter table public.reporting_newcomers enable row level security;
revoke all on public.reporting_newcomers from public, anon, authenticated;
grant select, delete on public.reporting_newcomers to authenticated;
grant insert (owner_id,name,email) on public.reporting_newcomers to authenticated;

create function public.reporting_can_manage_newcomer(p_owner uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select not public.reporting_onboarding_only() and exists (
    select 1 from public.reporting_profiles p where p.id = auth.uid() and p.status = 'active'
      and (p.role = 'admin' or p_owner in (select public.reporting_my_line_ids()))
  );
$$;
revoke all on function public.reporting_can_manage_newcomer(uuid) from public, anon;
grant execute on function public.reporting_can_manage_newcomer(uuid) to authenticated;

create policy newcomers_read on public.reporting_newcomers for select to authenticated using (
  public.reporting_can_manage_newcomer(owner_id) or (claimed_user_id = auth.uid()
    and exists (select 1 from public.reporting_profiles p where p.id = auth.uid() and p.status = 'active')));
create policy newcomers_insert on public.reporting_newcomers for insert to authenticated
  with check (public.reporting_can_manage_newcomer(owner_id));
create policy newcomers_delete on public.reporting_newcomers for delete to authenticated
  using (claimed_user_id is null and public.reporting_can_manage_newcomer(owner_id));

create function public.reporting_update_newcomer(p_id uuid,p_patch jsonb)
returns public.reporting_newcomers language plpgsql security definer set search_path = '' as $$
declare r public.reporting_newcomers;
begin
  select * into r from public.reporting_newcomers where id = p_id for update;
  if r.id is null or not (
    public.reporting_can_manage_newcomer(r.owner_id) or (r.claimed_user_id = auth.uid()
      and exists (select 1 from public.reporting_profiles where id = auth.uid() and status = 'active'))
  ) then raise exception 'Přístup zamítnut'; end if;
  if (p_patch ? 'email' or p_patch ? 'name' or p_patch ? 'owner_id') and
    (not public.reporting_can_manage_newcomer(r.owner_id) or r.claimed_user_id is not null)
  then raise exception 'Připojený účet nelze přepsat'; end if;
  if p_patch ? 'owner_id' and not public.reporting_can_manage_newcomer((p_patch->>'owner_id')::uuid)
  then raise exception 'Přístup zamítnut'; end if;
  update public.reporting_newcomers
  set name = coalesce(p_patch->>'name', name),
      owner_id = coalesce((p_patch->>'owner_id')::uuid, owner_id),
      email = case when p_patch ? 'email' then p_patch->>'email' else email end,
      ticks = coalesce(p_patch->'ticks', ticks),
      bu = coalesce((p_patch->>'bu')::int, bu),
      updated_at = now()
  where id = r.id returning * into r;
  return r;
end;
$$;
revoke all on function public.reporting_update_newcomer(uuid,jsonb) from public, anon;
grant execute on function public.reporting_update_newcomer(uuid,jsonb) to authenticated;

-- Až přihlášený, ověřený účet z akceptované pozvánky si připojí existující
-- záznam. Vazba manager_id ani postup se tím nepřepisují.
create function public.reporting_link_my_newcomer()
returns void language sql security definer set search_path = '' as $$
  update public.reporting_newcomers n
  set claimed_user_id = p.id, updated_at = now()
  from public.reporting_profiles p join auth.users u on u.id = p.id
  where p.id = auth.uid() and p.status = 'active' and p.role = 'user'
    and u.email_confirmed_at is not null and lower(u.email) = p.email
    and n.email = p.email and n.claimed_user_id is null
    and not exists (select 1 from public.reporting_newcomers n2 where n2.claimed_user_id = p.id)
    and exists (select 1 from public.reporting_invitations i
      where i.invite_token::text = u.raw_user_meta_data->>'invitation_token'
        and i.email = p.email and i.accepted_at is not null and i.revoked_at is null);
$$;
revoke all on function public.reporting_link_my_newcomer() from public, anon;
grant execute on function public.reporting_link_my_newcomer() to authenticated;

notify pgrst, 'reload schema';
commit;
