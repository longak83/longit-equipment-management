-- Persist the selected department scope for each PPE plan and save drafts atomically.
-- Apply after the PPE foundation, catalog hardening, and finalized-plan guards.

begin;

create table if not exists public.ppe_plan_departments (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.ppe_plans(id) on delete cascade,
  department_id uuid not null references public.org_departments(id) on delete restrict,
  org_unit_name_snapshot text not null,
  department_name_snapshot text not null,
  created_at timestamptz not null default now(),
  unique(plan_id, department_id)
);

create index if not exists ppe_plan_departments_plan_idx
  on public.ppe_plan_departments(plan_id);

alter table public.ppe_plan_departments enable row level security;

drop policy if exists "authenticated read ppe plan departments" on public.ppe_plan_departments;
create policy "authenticated read ppe plan departments"
  on public.ppe_plan_departments for select to authenticated using (true);

drop policy if exists "writers manage ppe plan departments" on public.ppe_plan_departments;
create policy "writers manage ppe plan departments"
  on public.ppe_plan_departments for all to authenticated
  using (public.has_write_access())
  with check (public.has_write_access());

drop trigger if exists ppe_plan_departments_finalized_guard on public.ppe_plan_departments;
create trigger ppe_plan_departments_finalized_guard
before insert or update or delete on public.ppe_plan_departments
for each row execute function public.ppe_prevent_finalized_plan_mutation();

create or replace function public.ppe_save_plan_draft(
  p_plan_id uuid,
  p_plan_name text,
  p_plan_year integer,
  p_department_ids uuid[]
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_plan_id uuid;
  v_department_count integer;
begin
  if auth.uid() is null or not public.has_write_access() then
    raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được lưu kế hoạch BHLĐ.';
  end if;

  if nullif(btrim(p_plan_name), '') is null or length(btrim(p_plan_name)) > 120 then
    raise exception 'Tên kế hoạch không hợp lệ (tối đa 120 ký tự).';
  end if;
  if p_plan_year is null or p_plan_year < 2000 or p_plan_year > 2200 then
    raise exception 'Năm kế hoạch không hợp lệ.';
  end if;
  if p_department_ids is null or cardinality(p_department_ids) = 0 then
    raise exception 'Kế hoạch phải có ít nhất một phòng/bộ phận.';
  end if;

  select count(distinct d.id)
    into v_department_count
  from public.org_departments d
  where d.id = any(p_department_ids);

  if v_department_count <> cardinality(p_department_ids) then
    raise exception 'Danh sách phòng/bộ phận có dữ liệu không hợp lệ hoặc bị trùng.';
  end if;

  if p_plan_id is null then
    insert into public.ppe_plans(plan_name, plan_year, status, created_by)
    values (btrim(p_plan_name), p_plan_year, 'draft', auth.uid())
    returning id into v_plan_id;
  else
    update public.ppe_plans
       set plan_name = btrim(p_plan_name),
           plan_year = p_plan_year,
           updated_at = now()
     where id = p_plan_id
       and status = 'draft'
    returning id into v_plan_id;

    if v_plan_id is null then
      raise exception 'Không tìm thấy bản nháp hoặc kế hoạch không còn ở trạng thái được chỉnh sửa.';
    end if;
  end if;

  delete from public.ppe_plan_departments
   where plan_id = v_plan_id;

  insert into public.ppe_plan_departments(
    plan_id, department_id, org_unit_name_snapshot, department_name_snapshot
  )
  select v_plan_id, d.id, u.name, d.name
    from public.org_departments d
    join public.org_units u on u.id = d.org_unit_id
   where d.id = any(p_department_ids);

  return v_plan_id;
end;
$$;

revoke all on function public.ppe_save_plan_draft(uuid,text,integer,uuid[]) from public, anon;
grant execute on function public.ppe_save_plan_draft(uuid,text,integer,uuid[]) to authenticated;

commit;
