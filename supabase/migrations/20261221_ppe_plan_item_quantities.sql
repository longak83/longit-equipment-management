-- Persist the calculated/overridden quantity for each selected quarterly PPE item.
-- Apply after 20261220_ppe_quarterly_plan_items.sql.

begin;

alter table public.ppe_plan_items
  add column if not exists planned_quantity numeric(14,3)
  check (planned_quantity is null or planned_quantity >= 0);

create or replace function public.ppe_save_plan_item_quantities(
  p_plan_id uuid,
  p_quantities jsonb
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
  v_distinct integer;
  v_updated integer;
begin
  if auth.uid() is null or not public.has_write_access() then
    raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được lưu số lượng BHLĐ.';
  end if;

  if not exists(select 1 from public.ppe_plans where id=p_plan_id and status='draft') then
    raise exception 'Chỉ được cập nhật số lượng của kế hoạch đang ở trạng thái bản nháp.';
  end if;

  if jsonb_typeof(p_quantities) <> 'array' or jsonb_array_length(p_quantities)=0 then
    raise exception 'Danh sách số lượng không hợp lệ.';
  end if;

  select count(*), count(distinct x.item_id)
    into v_count, v_distinct
  from jsonb_to_recordset(p_quantities) as x(item_id uuid, planned_quantity numeric);

  if v_count=0 or v_count<>v_distinct then
    raise exception 'Danh sách mặt hàng bị trùng hoặc không hợp lệ.';
  end if;

  if exists(
    select 1 from jsonb_to_recordset(p_quantities) as x(item_id uuid, planned_quantity numeric)
    where x.planned_quantity is null or x.planned_quantity < 0
  ) then
    raise exception 'Số lượng phải được nhập và không được âm.';
  end if;

  update public.ppe_plan_items pi
     set planned_quantity=x.planned_quantity
    from jsonb_to_recordset(p_quantities) as x(item_id uuid, planned_quantity numeric)
   where pi.plan_id=p_plan_id and pi.item_id=x.item_id;

  get diagnostics v_updated = row_count;
  if v_updated<>v_count then
    raise exception 'Có mặt hàng không thuộc kế hoạch quý này. Vui lòng tải lại danh sách.';
  end if;

  return v_updated;
end;
$$;

revoke all on function public.ppe_save_plan_item_quantities(uuid,jsonb) from public, anon;
grant execute on function public.ppe_save_plan_item_quantities(uuid,jsonb) to authenticated;

commit;
