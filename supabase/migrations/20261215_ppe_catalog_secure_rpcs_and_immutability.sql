-- Harden PPE catalog writes after migration 20261214_ppe_catalog_lock_audit_and_plan_foundation.sql.
-- IMPORTANT: this migration is additive. Apply only after reviewing and applying 20261214 first.
-- All catalog edits and their audit rows happen in one transaction through a SECURITY DEFINER RPC.

begin;

create table if not exists public.ppe_catalog_lock_log (
  id bigint generated always as identity primary key,
  is_locked boolean not null,
  reason text not null,
  changed_by uuid references auth.users(id) on delete set null,
  changed_at timestamptz not null default now()
);

alter table public.ppe_catalog_lock_log enable row level security;
drop policy if exists "admins read ppe catalog lock log" on public.ppe_catalog_lock_log;
create policy "admins read ppe catalog lock log"
  on public.ppe_catalog_lock_log for select to authenticated
  using (public.current_user_role() = 'admin');

-- The trigger must be able to write the audit log even though authenticated clients
-- have no INSERT/UPDATE/DELETE policy on that table.
create or replace function public.ppe_catalog_guard_and_audit()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_locked boolean;
  v_reason text;
  v_id text;
  v_old jsonb;
  v_new jsonb;
  v_key text;
begin
  if public.current_user_role() is distinct from 'admin' then
    raise exception 'Chỉ Admin được điều chỉnh danh mục BHLĐ.';
  end if;

  select is_locked into v_locked
  from public.ppe_catalog_settings
  where id = true
  for update;

  if coalesce(v_locked, true) then
    raise exception 'Danh mục BHLĐ đang khóa. Hãy mở khóa trước khi chỉnh sửa.';
  end if;

  -- Set by ppe_admin_save_catalog_item() in the SAME transaction as these writes.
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
$$;

-- Atomic catalog save: reason, item fields, norm rows, and audit rows commit or roll back together.
create or replace function public.ppe_admin_save_catalog_item(
  p_item_id uuid,
  p_item_code text,
  p_item_name text,
  p_unit text,
  p_unit_price numeric,
  p_is_active boolean,
  p_sort_order integer,
  p_norms jsonb,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_item_id uuid;
  v_locked boolean;
  v_norm jsonb;
begin
  if auth.uid() is null or public.current_user_role() is distinct from 'admin' then
    raise exception 'Chỉ Admin đã đăng nhập mới được điều chỉnh danh mục BHLĐ.';
  end if;
  if nullif(btrim(p_reason), '') is null then
    raise exception 'Phải nhập lý do điều chỉnh danh mục BHLĐ.';
  end if;
  if nullif(btrim(p_item_name), '') is null or nullif(btrim(p_unit), '') is null then
    raise exception 'Tên mặt hàng và đơn vị tính không được để trống.';
  end if;
  if p_unit_price is not null and p_unit_price < 0 then
    raise exception 'Đơn giá không hợp lệ.';
  end if;
  if p_norms is not null and jsonb_typeof(p_norms) <> 'array' then
    raise exception 'Danh sách định mức phải có dạng mảng JSON.';
  end if;

  select is_locked into v_locked
  from public.ppe_catalog_settings
  where id = true
  for update;
  if coalesce(v_locked, true) then
    raise exception 'Danh mục BHLĐ đang khóa.';
  end if;

  perform set_config('app.ppe_change_reason', btrim(p_reason), true);

  if p_item_id is null then
    insert into public.ppe_items(item_code, item_name, unit, default_unit_price, is_active, sort_order)
    values (nullif(btrim(p_item_code), ''), btrim(p_item_name), btrim(p_unit), p_unit_price,
            coalesce(p_is_active, true), coalesce(p_sort_order, 0))
    returning id into v_item_id;
  else
    update public.ppe_items
    set item_code = nullif(btrim(p_item_code), ''),
        item_name = btrim(p_item_name),
        unit = btrim(p_unit),
        default_unit_price = p_unit_price,
        is_active = coalesce(p_is_active, true),
        sort_order = coalesce(p_sort_order, 0)
    where id = p_item_id
    returning id into v_item_id;
    if v_item_id is null then
      raise exception 'Không tìm thấy mặt hàng BHLĐ cần cập nhật.';
    end if;
  end if;

  for v_norm in select value from jsonb_array_elements(coalesce(p_norms, '[]'::jsonb))
  loop
    if nullif(v_norm ->> 'group_code', '') is null
       or nullif(v_norm ->> 'allowance', '') is null then
      raise exception 'Mỗi định mức phải có group_code và allowance.';
    end if;
    insert into public.ppe_item_norms(item_id, group_code, allowance, cycle_years, allocation_rule)
    values (
      v_item_id,
      v_norm ->> 'group_code',
      (v_norm ->> 'allowance')::numeric,
      coalesce(nullif(v_norm ->> 'cycle_years', '')::integer, 1),
      coalesce(nullif(v_norm ->> 'allocation_rule', ''), 'quarterly')
    )
    on conflict(item_id, group_code) do update
      set allowance = excluded.allowance,
          cycle_years = excluded.cycle_years,
          allocation_rule = excluded.allocation_rule;
  end loop;

  return v_item_id;
end;
$$;

-- Avoid calling the old two-step reason setter: its transaction-local value cannot
-- survive a separate HTTP/RPC request and therefore is not a valid edit workflow.
create or replace function public.ppe_set_catalog_change_reason(p_reason text)
returns void
language plpgsql
security invoker
set search_path = pg_catalog, public
as $$
begin
  raise exception 'Hàm này đã ngừng sử dụng. Hãy dùng ppe_admin_save_catalog_item() để lưu kèm lý do trong cùng giao dịch.';
end;
$$;

create or replace function public.ppe_set_catalog_lock(p_locked boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_reason text;
begin
  if auth.uid() is null or public.current_user_role() is distinct from 'admin' then
    raise exception 'Chỉ Admin đã đăng nhập mới được khóa/mở khóa danh mục BHLĐ.';
  end if;
  v_reason := nullif(btrim(p_reason), '');
  if v_reason is null then
    raise exception 'Phải nhập lý do khóa/mở khóa danh mục BHLĐ.';
  end if;

  update public.ppe_catalog_settings
  set is_locked = coalesce(p_locked, true),
      unlocked_by = case when coalesce(p_locked, true) then null else auth.uid() end,
      unlocked_at = case when coalesce(p_locked, true) then null else now() end,
      updated_at = now()
  where id = true;

  if not found then
    raise exception 'Chưa khởi tạo cấu hình danh mục BHLĐ.';
  end if;

  insert into public.ppe_catalog_lock_log(is_locked, reason, changed_by)
  values (coalesce(p_locked, true), v_reason, auth.uid());
end;
$$;

-- A finalized plan and its captured catalog values are historical records.
create or replace function public.ppe_prevent_finalized_plan_mutation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_old_plan_id uuid;
  v_new_plan_id uuid;
  v_old_status text;
  v_new_status text;
begin
  if tg_table_name = 'ppe_plans' then
    if tg_op = 'DELETE' then
      if old.status = 'finalized' then
        raise exception 'Không thể xóa kế hoạch BHLĐ đã chốt.';
      end if;
      return old;
    end if;
    if old.status = 'finalized' then
      raise exception 'Không thể chỉnh sửa kế hoạch BHLĐ đã chốt.';
    end if;
    return new;
  end if;

  if tg_op <> 'INSERT' then
    v_old_plan_id := old.plan_id;
    select status into v_old_status from public.ppe_plans where id = v_old_plan_id;
    if v_old_status = 'finalized' then
      raise exception 'Không thể sửa hoặc xóa dữ liệu thuộc kế hoạch BHLĐ đã chốt.';
    end if;
  end if;

  if tg_op <> 'DELETE' then
    v_new_plan_id := new.plan_id;
    select status into v_new_status from public.ppe_plans where id = v_new_plan_id;
    if v_new_status = 'finalized' then
      raise exception 'Không thể thêm hoặc chuyển dữ liệu vào kế hoạch BHLĐ đã chốt.';
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

drop trigger if exists ppe_plans_finalized_guard on public.ppe_plans;
create trigger ppe_plans_finalized_guard
before update or delete on public.ppe_plans
for each row execute function public.ppe_prevent_finalized_plan_mutation();

drop trigger if exists ppe_plan_snapshots_finalized_guard on public.ppe_plan_item_snapshots;
create trigger ppe_plan_snapshots_finalized_guard
before insert or update or delete on public.ppe_plan_item_snapshots
for each row execute function public.ppe_prevent_finalized_plan_mutation();

drop trigger if exists ppe_plan_employee_groups_finalized_guard on public.ppe_plan_employee_groups;
create trigger ppe_plan_employee_groups_finalized_guard
before insert or update or delete on public.ppe_plan_employee_groups
for each row execute function public.ppe_prevent_finalized_plan_mutation();

-- No direct client writes to the catalog or settings. Catalog writes go through the RPC above.
revoke insert, update, delete on public.ppe_catalog_settings from anon, authenticated;
revoke insert, update, delete on public.ppe_items from anon, authenticated;
revoke insert, update, delete on public.ppe_item_norms from anon, authenticated;
revoke insert, update, delete on public.ppe_catalog_change_log from anon, authenticated;
revoke insert, update, delete on public.ppe_catalog_lock_log from anon, authenticated;

revoke all on function public.ppe_admin_save_catalog_item(uuid,text,text,text,numeric,boolean,integer,jsonb,text) from public, anon;
grant execute on function public.ppe_admin_save_catalog_item(uuid,text,text,text,numeric,boolean,integer,jsonb,text) to authenticated;

revoke all on function public.ppe_set_catalog_lock(boolean,text) from public, anon;
grant execute on function public.ppe_set_catalog_lock(boolean,text) to authenticated;

revoke all on function public.ppe_set_catalog_change_reason(text) from public, anon;
grant execute on function public.ppe_set_catalog_change_reason(text) to authenticated;

commit;
