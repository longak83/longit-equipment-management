-- Quarterly PPE plans and per-quarter selected item snapshots.
-- Apply after 20261219_ppe_plan_employee_group_assignment.sql.
begin;
alter table public.ppe_plans add column if not exists plan_quarter smallint not null default 1 check(plan_quarter between 1 and 4);
alter table public.ppe_plans drop constraint if exists ppe_plans_plan_year_plan_name_key;
alter table public.ppe_plans add constraint ppe_plans_year_quarter_name_key unique(plan_year,plan_quarter,plan_name);
create table if not exists public.ppe_plan_items (
 id uuid primary key default gen_random_uuid(),
 plan_id uuid not null references public.ppe_plans(id) on delete cascade,
 item_id uuid not null references public.ppe_items(id) on delete restrict,
 item_name_snapshot text not null,
 unit_snapshot text not null,
 unit_price numeric(14,2) not null check(unit_price>=0),
 created_at timestamptz not null default now(),
 unique(plan_id,item_id)
);
alter table public.ppe_plan_items enable row level security;
drop policy if exists "authenticated read ppe plan items" on public.ppe_plan_items;
create policy "authenticated read ppe plan items" on public.ppe_plan_items for select to authenticated using(true);
drop policy if exists "writers manage ppe plan items" on public.ppe_plan_items;
create policy "writers manage ppe plan items" on public.ppe_plan_items for all to authenticated using(public.has_write_access()) with check(public.has_write_access());
drop trigger if exists ppe_plan_items_finalized_guard on public.ppe_plan_items;
create trigger ppe_plan_items_finalized_guard before insert or update or delete on public.ppe_plan_items for each row execute function public.ppe_prevent_finalized_plan_mutation();
drop function if exists public.ppe_save_plan_draft(uuid,text,integer,uuid[]);
create or replace function public.ppe_save_plan_draft(p_plan_id uuid,p_plan_name text,p_plan_year integer,p_plan_quarter smallint,p_department_ids uuid[])
returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_plan_id uuid; v_department_count integer;
begin
 if auth.uid() is null or not public.has_write_access() then raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được lưu kế hoạch BHLĐ.'; end if;
 if nullif(btrim(p_plan_name),'') is null or length(btrim(p_plan_name))>120 then raise exception 'Tên kế hoạch không hợp lệ (tối đa 120 ký tự).'; end if;
 if p_plan_year is null or p_plan_year<2000 or p_plan_year>2200 then raise exception 'Năm kế hoạch không hợp lệ.'; end if;
 if p_plan_quarter is null or p_plan_quarter not between 1 and 4 then raise exception 'Quý kế hoạch không hợp lệ.'; end if;
 if p_department_ids is null or cardinality(p_department_ids)=0 then raise exception 'Kế hoạch phải có ít nhất một phòng/bộ phận.'; end if;
 select count(distinct d.id) into v_department_count from public.org_departments d where d.id=any(p_department_ids);
 if v_department_count<>cardinality(p_department_ids) then raise exception 'Danh sách phòng/bộ phận có dữ liệu không hợp lệ hoặc bị trùng.'; end if;
 if p_plan_id is null then
  insert into public.ppe_plans(plan_name,plan_year,plan_quarter,status,created_by) values(btrim(p_plan_name),p_plan_year,p_plan_quarter,'draft',auth.uid()) returning id into v_plan_id;
 else
  update public.ppe_plans set plan_name=btrim(p_plan_name),plan_year=p_plan_year,plan_quarter=p_plan_quarter,updated_at=now() where id=p_plan_id and status='draft' returning id into v_plan_id;
  if v_plan_id is null then raise exception 'Không tìm thấy bản nháp hoặc kế hoạch không còn ở trạng thái được chỉnh sửa.'; end if;
 end if;
 delete from public.ppe_plan_departments where plan_id=v_plan_id;
 insert into public.ppe_plan_departments(plan_id,department_id,org_unit_name_snapshot,department_name_snapshot)
 select v_plan_id,d.id,u.name,d.name from public.org_departments d join public.org_units u on u.id=d.org_unit_id where d.id=any(p_department_ids);
 return v_plan_id;
end $$;
revoke all on function public.ppe_save_plan_draft(uuid,text,integer,smallint,uuid[]) from public,anon;
grant execute on function public.ppe_save_plan_draft(uuid,text,integer,smallint,uuid[]) to authenticated;
create or replace function public.ppe_save_plan_items(p_plan_id uuid,p_items jsonb)
returns integer language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_count integer; v_valid integer;
begin
 if auth.uid() is null or not public.has_write_access() then raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được lưu mặt hàng kế hoạch.'; end if;
 if not exists(select 1 from public.ppe_plans where id=p_plan_id and status='draft') then raise exception 'Chỉ được chỉnh sửa mặt hàng của bản nháp.'; end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'Phải chọn ít nhất một mặt hàng.'; end if;
 select count(*),count(distinct x.item_id) into v_count,v_valid from jsonb_to_recordset(p_items) as x(item_id uuid,unit_price numeric);
 if v_count=0 or v_count<>v_valid then raise exception 'Danh sách mặt hàng không hợp lệ hoặc bị trùng.'; end if;
 if exists(select 1 from jsonb_to_recordset(p_items) as x(item_id uuid,unit_price numeric) where x.unit_price is null or x.unit_price<0) then raise exception 'Đơn giá phải lớn hơn hoặc bằng 0.'; end if;
 if (select count(*) from public.ppe_items i where i.is_active and i.id in(select x.item_id from jsonb_to_recordset(p_items) as x(item_id uuid,unit_price numeric)))<>v_count then raise exception 'Có mặt hàng không tồn tại hoặc đã ngừng hoạt động.'; end if;
 delete from public.ppe_plan_item_snapshots where plan_id=p_plan_id;
 delete from public.ppe_plan_items where plan_id=p_plan_id;
 insert into public.ppe_plan_items(plan_id,item_id,item_name_snapshot,unit_snapshot,unit_price)
 select p_plan_id,i.id,i.item_name,i.unit,x.unit_price from jsonb_to_recordset(p_items) as x(item_id uuid,unit_price numeric) join public.ppe_items i on i.id=x.item_id and i.is_active;
 insert into public.ppe_plan_item_snapshots(plan_id,item_id,item_name,unit,unit_price,group_code,allowance,cycle_years,allocation_rule)
 select p_plan_id,i.id,i.item_name,i.unit,x.unit_price,n.group_code,n.allowance,n.cycle_years,n.allocation_rule
 from jsonb_to_recordset(p_items) as x(item_id uuid,unit_price numeric) join public.ppe_items i on i.id=x.item_id and i.is_active join public.ppe_item_norms n on n.item_id=i.id;
 return v_count;
end $$;
revoke all on function public.ppe_save_plan_items(uuid,jsonb) from public,anon;
grant execute on function public.ppe_save_plan_items(uuid,jsonb) to authenticated;
commit;
