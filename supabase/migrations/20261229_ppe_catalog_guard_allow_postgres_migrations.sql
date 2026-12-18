-- Allow trusted database-owner maintenance migrations to update the PPE catalog.
-- Application sessions still require an authenticated user with the admin role.
-- Do not disable the audit trigger: catalog changes remain locked/reason-checked/audited.

begin;

create or replace function public.ppe_catalog_guard_and_audit()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_locked boolean;
  v_reason text;
  v_id text;
  v_old jsonb;
  v_new jsonb;
  v_key text;
begin
  -- SQL Editor / trusted migration sessions connect as the database owner.
  -- PostgREST application sessions use the authenticator session role instead,
  -- and therefore must pass the normal application Admin check.
  if session_user <> 'postgres'
     and public.current_user_role() is distinct from 'admin' then
    raise exception 'Chỉ Admin được điều chỉnh danh mục BHLĐ.';
  end if;

  select is_locked into v_locked
  from public.ppe_catalog_settings
  where id = true
  for update;

  if coalesce(v_locked, true) then
    raise exception 'Danh mục BHLĐ đang khóa. Hãy mở khóa trước khi chỉnh sửa.';
  end if;

  v_reason := nullif(btrim(current_setting('app.ppe_change_reason', true)), '');
  if v_reason is null then
    raise exception 'Thiếu lý do điều chỉnh danh mục BHLĐ.';
  end if;

  v_id := case when tg_op = 'DELETE' then old.id::text else new.id::text end;
  v_old := case when tg_op = 'INSERT' then null else to_jsonb(old) end;
  v_new := case when tg_op = 'DELETE' then null else to_jsonb(new) end;

  for v_key in
    select k
    from jsonb_object_keys(coalesce(v_old, '{}'::jsonb) || coalesce(v_new, '{}'::jsonb)) as keys(k)
  loop
    if (v_old -> v_key) is distinct from (v_new -> v_key)
       and v_key not in ('updated_at') then
      insert into public.ppe_catalog_change_log
        (table_name, record_id, field_name, old_value, new_value, reason, changed_by)
      values
        (tg_table_name, v_id, v_key, v_old -> v_key, v_new -> v_key, v_reason, auth.uid());
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
  end if;
  return new;
end;
$function$;

commit;
