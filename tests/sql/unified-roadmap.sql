\set ON_ERROR_STOP on
begin;
alter table auth.users disable trigger all;
insert into public.reporting_system_config(config_key,config_value)
values ('company_domain','gfsgroup.cz') on conflict do nothing;
insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
values ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','mentor@gfsgroup.cz',now(),'{}'),
       ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','newcomer@gfsgroup.cz',null,
        '{"invitation_token":"cccccccc-cccc-4ccc-8ccc-cccccccccccc"}'),
       ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','stranger@gfsgroup.cz',now(),'{}');
insert into public.reporting_profiles(id,email,name,position,role,onboarding_only)
select id,email,split_part(email,'@',1),'T','user',email like 'newcomer%' from auth.users
where id in ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','dddddddd-dddd-4ddd-8ddd-dddddddddddd');
insert into public.reporting_invitations(email,name,position,role,invite_token,accepted_at,created_by)
values ('newcomer@gfsgroup.cz','Newcomer','T','user','cccccccc-cccc-4ccc-8ccc-cccccccccccc',now(),
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.reporting_newcomers(id,name,email,owner_id,bu,ticks)
values ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','Newcomer','newcomer@gfsgroup.cz',
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',125,'{"fixture":true}');
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
set local role authenticated;
select public.reporting_link_my_newcomer();
do $$ begin
  if exists (select 1 from public.reporting_newcomers) then raise exception 'Neověřený účet vidí záznam'; end if;
end $$;
reset role;
update auth.users set email_confirmed_at = now() where email = 'newcomer@gfsgroup.cz';
set local role authenticated;
select public.reporting_link_my_newcomer();
do $$ begin
  if not exists (select 1 from public.reporting_newcomers where bu = 125 and ticks = '{"fixture":true}') then
    raise exception 'Po připojení chybí postup';
  end if;
  if exists (select 1 from public.reporting_profiles where id = auth.uid() and manager_id is not null) then
    raise exception 'Připojení změnilo nadřízeného';
  end if;
  perform public.reporting_update_newcomer('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','{"bu":150}');
  begin
    perform public.reporting_update_newcomer('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','{"email":"other@gfsgroup.cz"}');
    raise exception 'Změna e-mailu neměla projít';
  exception when others then
    if sqlerrm <> 'Připojený účet nelze přepsat' then raise; end if;
  end;
  begin
    perform public.reporting_create_report('', '[{"type":"project","status":"active","title":"Test"}]');
    raise exception 'Omezený účet mohl vytvořit report';
  exception when others then
    if sqlerrm <> 'Účet má přístup jen k roadmapě' then raise; end if;
  end;
end $$;
select set_config('request.jwt.claim.sub','dddddddd-dddd-4ddd-8ddd-dddddddddddd',true);
do $$ begin
  if exists (select 1 from public.reporting_newcomers) then raise exception 'Cizí účet vidí roadmapu'; end if;
end $$;
rollback;
