begin;

-- Remove only the date/time requirement. Preserve the active definitions,
-- including ownership checks in installations that already have team visibility.
do $migration$
declare
  definition text;
  guard text;
begin
  select pg_get_functiondef('public.reporting_create_report(text,jsonb)'::regprocedure) into definition;
  guard := $guard$if nullif(item ->> 'dueDate', '') is null or nullif(item ->> 'dueTime', '') is null then
          raise exception 'Úvodní rozhovor musí mít datum a čas';
        end if;$guard$;
  if strpos(definition, guard) = 0 then
    raise exception 'Neočekávaná definice reporting_create_report; migrace se neprovedla.';
  end if;
  execute replace(definition, guard, 'null;');

  select pg_get_functiondef('public.reporting_update_appointment(uuid,text,text,numeric,date,time,text,text,uuid)'::regprocedure) into definition;
  guard := $guard$if p_due_date is null or p_due_time is null then raise exception 'Úvodní rozhovor musí mít datum a čas'; end if;$guard$;
  if strpos(definition, guard) = 0 then
    raise exception 'Neočekávaná definice reporting_update_appointment; migrace se neprovedla.';
  end if;
  execute replace(definition, guard, 'null;');
end;
$migration$;

commit;
