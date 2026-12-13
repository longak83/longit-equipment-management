-- Make the catalog editor's norm list authoritative for an item.
-- Blank group allowances in the UI mean remove that item's norm for the group;
-- deletions are audited by the existing PPE catalog trigger.

begin;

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
  if p_norms is null or jsonb_typeof(p_norms) <> 'array' then
    raise exception 'Danh sách định mức phải là mảng JSON đầy đủ (có thể là mảng rỗng).';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_norms) as submitted(value)
    where jsonb_typeof(submitted.value) <> 'object'
  ) then
    raise exception 'Mỗi định mức phải là một đối tượng JSON.';
  end if;
  if exists (
    select submitted.value ->> 'group_code'
    from jsonb_array_elements(p_norms) as submitted(value)
    group by submitted.value ->> 'group_code'
    having count(*) > 1
  ) then
    raise exception 'Danh sách định mức không được có nhóm bị trùng.';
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

  -- Remove norms omitted from the submitted full set. The trigger records each removal.
  delete from public.ppe_item_norms existing
  where existing.item_id = v_item_id
    and not exists (
      select 1
      from jsonb_array_elements(coalesce(p_norms, '[]'::jsonb)) submitted
      where submitted ->> 'group_code' = existing.group_code
    );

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

revoke all on function public.ppe_admin_save_catalog_item(uuid,text,text,text,numeric,boolean,integer,jsonb,text) from public, anon;
grant execute on function public.ppe_admin_save_catalog_item(uuid,text,text,text,numeric,boolean,integer,jsonb,text) to authenticated;

commit;
