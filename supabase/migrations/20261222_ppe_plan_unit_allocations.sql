-- Store quarterly PPE quantities broken down by organizational unit.
-- Apply after 20261221_ppe_plan_item_quantities.sql.
begin;
create table if not exists public.ppe_plan_unit_allocations (
 id uuid primary key default gen_random_uuid(),
 plan_id uuid not null references public.ppe_plans(id) on delete cascade,
 item_id uuid not null references public.ppe_items(id),
 org_unit_id uuid not null references public.org_units(id),
 planned_quantity numeric(14,3) not null check (planned_quantity >= 0),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(plan_id,item_id,org_unit_id)
);
alter table public.ppe_plan_unit_allocations enable row level security;
drop policy if exists ppe_plan_unit_allocations_read on public.ppe_plan_unit_allocations;
create policy ppe_plan_unit_allocations_read on public.ppe_plan_unit_allocations
 for select to authenticated using (auth.uid() is not null);
drop policy if exists ppe_plan_unit_allocations_write on public.ppe_plan_unit_allocations;
create policy ppe_plan_unit_allocations_write on public.ppe_plan_unit_allocations
 for all to authenticated using (auth.uid() is not null and public.has_write_access())
 with check (auth.uid() is not null and public.has_write_access());
create or replace function public.ppe_save_plan_unit_allocations(p_plan_id uuid,p_allocations jsonb)
returns integer language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_count integer; v_distinct integer; v_updated integer;
begin
 if auth.uid() is null or not public.has_write_access() then
  raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được lưu phân bổ BHLĐ.';
 end if;
 if not exists(select 1 from public.ppe_plans where id=p_plan_id and status='draft') then
  raise exception 'Chỉ được cập nhật phân bổ của kế hoạch đang ở trạng thái bản nháp.';
 end if;
 if p_allocations is null or jsonb_typeof(p_allocations)<>'array' or jsonb_array_length(p_allocations)=0 then
  raise exception 'Danh sách phân bổ không hợp lệ.';
 end if;
 select count(*),count(distinct (x.item_id,x.org_unit_id))
 into v_count,v_distinct
 from jsonb_to_recordset(p_allocations) as x(item_id uuid,org_unit_id uuid,planned_quantity numeric);
 if v_count=0 or v_count<>v_distinct then raise exception 'Danh sách có dòng trùng hoặc không hợp lệ.'; end if;
 if exists(select 1 from jsonb_to_recordset(p_allocations) as x(item_id uuid,org_unit_id uuid,planned_quantity numeric)
  where x.item_id is null or x.org_unit_id is null or x.planned_quantity is null or x.planned_quantity<0) then
  raise exception 'Mặt hàng, đơn vị và số lượng phải được nhập hợp lệ; số lượng không được âm.';
 end if;
 if exists(select 1 from jsonb_to_recordset(p_allocations) as x(item_id uuid,org_unit_id uuid,planned_quantity numeric)
  where not exists(select 1 from public.ppe_plan_items pi where pi.plan_id=p_plan_id and pi.item_id=x.item_id)) then
  raise exception 'Có mặt hàng không thuộc kế hoạch quý này.';
 end if;
 if exists(
  select 1
  from jsonb_to_recordset(p_allocations) as x(item_id uuid,org_unit_id uuid,planned_quantity numeric)
  where not exists(
   select 1
   from public.ppe_plan_departments pd
   join public.org_departments d on d.id=pd.department_id
   where pd.plan_id=p_plan_id and d.org_unit_id=x.org_unit_id
  )
 ) then
  raise exception 'Có đơn vị nằm ngoài phạm vi phòng/bộ phận của kế hoạch.';
 end if;

 -- Replace only the item allocations included in this save payload.
 -- Keep other selected items intact; remove orphan allocations for items no longer in the plan.
 delete from public.ppe_plan_unit_allocations a
 where a.plan_id=p_plan_id
   and (
    not exists(select 1 from public.ppe_plan_items pi where pi.plan_id=p_plan_id and pi.item_id=a.item_id)
    or exists(select 1 from jsonb_to_recordset(p_allocations) as x(item_id uuid,org_unit_id uuid,planned_quantity numeric) where x.item_id=a.item_id)
   );
 insert into public.ppe_plan_unit_allocations(plan_id,item_id,org_unit_id,planned_quantity)
 select p_plan_id,x.item_id,x.org_unit_id,x.planned_quantity
 from jsonb_to_recordset(p_allocations) as x(item_id uuid,org_unit_id uuid,planned_quantity numeric);
 get diagnostics v_updated=row_count;
 update public.ppe_plan_items pi
 set planned_quantity=totals.total_quantity
 from (
  select item_id,sum(planned_quantity) as total_quantity
  from public.ppe_plan_unit_allocations
  where plan_id=p_plan_id
  group by item_id
 ) totals
 where pi.plan_id=p_plan_id and pi.item_id=totals.item_id;
 return v_updated;
end $$;
revoke all on function public.ppe_save_plan_unit_allocations(uuid,jsonb) from public,anon;
grant execute on function public.ppe_save_plan_unit_allocations(uuid,jsonb) to authenticated;
commit;
