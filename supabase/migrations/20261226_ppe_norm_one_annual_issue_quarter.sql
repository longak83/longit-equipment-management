-- Store the selected issuance quarter for annual PPE norms of one unit per person.
-- Apply after the PPE quarterly plan and item snapshot migrations.
begin;

alter table public.ppe_plan_item_snapshots
  add column if not exists issue_quarter smallint
  check (issue_quarter is null or issue_quarter between 1 and 4);

create or replace function public.ppe_save_plan_norm_quarter(
  p_plan_id uuid,
  p_item_id uuid,
  p_group_code text,
  p_issue_quarter smallint
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_allowance numeric;
  v_item_name text;
  v_unit text;
  v_updated integer;
begin
  if auth.uid() is null or not public.has_write_access() then
    raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được chọn quý cấp phát BHLĐ.';
  end if;

  if not exists (
    select 1 from public.ppe_plans
    where id = p_plan_id and status = 'draft'
  ) then
    raise exception 'Chỉ được thay đổi quý cấp phát trong kế hoạch bản nháp.';
  end if;

  if p_issue_quarter is not null and p_issue_quarter not between 1 and 4 then
    raise exception 'Quý cấp phát phải từ 1 đến 4.';
  end if;

  select s.allowance, s.item_name, s.unit
    into v_allowance, v_item_name, v_unit
  from public.ppe_plan_item_snapshots s
  where s.plan_id = p_plan_id
    and s.item_id = p_item_id
    and s.group_code = p_group_code
  for update;

  if not found then
    raise exception 'Không tìm thấy dòng định mức trong kế hoạch.';
  end if;

  if v_allowance not in (1,0.5) or lower(coalesce(v_unit,'')) = 'kg'
     or lower(coalesce(v_item_name,'')) like '%xà phòng%'
     or lower(coalesce(v_item_name,'')) like '%xa phong%' then
    raise exception 'Chỉ mặt hàng định mức 1 đơn vị hoặc 0,5 đơn vị/người/năm mới được chọn một quý cấp phát.';
  end if;

  update public.ppe_plan_item_snapshots
     set issue_quarter = p_issue_quarter
   where plan_id = p_plan_id
     and item_id = p_item_id
     and group_code = p_group_code;

  get diagnostics v_updated = row_count;
  return v_updated;
end;
$$;

revoke all on function public.ppe_save_plan_norm_quarter(uuid,uuid,text,smallint) from public, anon;
grant execute on function public.ppe_save_plan_norm_quarter(uuid,uuid,text,smallint) to authenticated;

commit;
