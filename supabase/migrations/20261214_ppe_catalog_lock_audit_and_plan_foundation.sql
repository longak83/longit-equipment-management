-- PPE catalog foundation: locked-by-default catalog, unique employee group assignment per plan, immutable change history.
begin;

create table if not exists public.ppe_catalog_settings (
  id boolean primary key default true check (id = true),
  is_locked boolean not null default true,
  unlocked_by uuid references auth.users(id) on delete set null,
  unlocked_at timestamptz,
  updated_at timestamptz not null default now()
);
insert into public.ppe_catalog_settings(id,is_locked) values(true,true)
on conflict(id) do nothing;

create table if not exists public.ppe_items (
  id uuid primary key default gen_random_uuid(),
  item_code text unique,
  item_name text not null unique,
  unit text not null,
  default_unit_price numeric(14,2) check(default_unit_price is null or default_unit_price >= 0),
  is_active boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.ppe_allowance_groups (
  group_code text primary key,
  group_name text not null unique,
  sort_order integer not null default 0,
  is_active boolean not null default true
);
insert into public.ppe_allowance_groups(group_code,group_name,sort_order) values
 ('GS','Giám sát',1),('CUNG','Cung',2),('DL','Điện lực',3),('TT','Thông tin',4),
 ('DTDB','Điện thoại điện báo',5),('TRAM_KTU','Trạm Kiểm tu',6),('TO_TB_DT','Tổ TB-Điện tử',7),
 ('THU_KHO','Thủ kho',8),('BAO_VE','Bảo vệ',9)
on conflict(group_code) do update set group_name=excluded.group_name,sort_order=excluded.sort_order;

create table if not exists public.ppe_item_norms (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.ppe_items(id) on delete restrict,
  group_code text not null references public.ppe_allowance_groups(group_code) on delete restrict,
  allowance numeric(12,4) not null check(allowance >= 0),
  cycle_years integer not null default 1 check(cycle_years > 0),
  allocation_rule text not null default 'quarterly' check(allocation_rule in ('quarterly','biennial_rotation','manual')),
  updated_at timestamptz not null default now(),
  unique(item_id,group_code)
);

-- A plan can assign exactly one allowance group to each employee.
create table if not exists public.ppe_plans (
  id uuid primary key default gen_random_uuid(),
  plan_name text not null,
  plan_year integer not null check(plan_year between 2000 and 2200),
  status text not null default 'draft' check(status in ('draft','review','finalized','cancelled')),
  catalog_locked_at_creation boolean not null default true,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(plan_year,plan_name)
);
create table if not exists public.ppe_plan_employee_groups (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.ppe_plans(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete restrict,
  group_code text not null references public.ppe_allowance_groups(group_code) on delete restrict,
  assigned_by uuid references auth.users(id) on delete set null,
  assigned_at timestamptz not null default now(),
  confirmed_at timestamptz,
  unique(plan_id,employee_id)
);
create index if not exists ppe_plan_employee_groups_plan_idx on public.ppe_plan_employee_groups(plan_id,group_code);

-- Store the catalog values used by a plan so later price/norm edits cannot rewrite finalized history.
create table if not exists public.ppe_plan_item_snapshots (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.ppe_plans(id) on delete cascade,
  item_id uuid not null references public.ppe_items(id) on delete restrict,
  item_name text not null,
  unit text not null,
  unit_price numeric(14,2),
  group_code text not null references public.ppe_allowance_groups(group_code) on delete restrict,
  allowance numeric(12,4) not null,
  cycle_years integer not null,
  allocation_rule text not null,
  captured_at timestamptz not null default now(),
  unique(plan_id,item_id,group_code)
);

create table if not exists public.ppe_catalog_change_log (
  id bigint generated always as identity primary key,
  table_name text not null,
  record_id text not null,
  field_name text not null,
  old_value jsonb,
  new_value jsonb,
  reason text not null,
  changed_by uuid references auth.users(id) on delete set null,
  changed_at timestamptz not null default now()
);

create or replace function public.ppe_catalog_guard_and_audit()
returns trigger language plpgsql security invoker set search_path=public as $$
declare v_locked boolean; v_reason text; v_id text; v_old jsonb; v_new jsonb; v_key text;
begin
  if public.current_user_role() <> 'admin' then
    raise exception 'Chỉ Admin được điều chỉnh danh mục BHLĐ.';
  end if;
  select is_locked into v_locked from public.ppe_catalog_settings where id=true;
  if coalesce(v_locked,true) then
    raise exception 'Danh mục BHLĐ đang khóa. Hãy mở khóa trước khi chỉnh sửa.';
  end if;
  v_reason := nullif(btrim(current_setting('app.ppe_change_reason',true)),'');
  if v_reason is null then
    raise exception 'Phải nhập lý do điều chỉnh danh mục BHLĐ.';
  end if;
  v_id := case when TG_OP='DELETE' then old.id::text else new.id::text end;
  v_old := case when TG_OP='INSERT' then null else to_jsonb(old) end;
  v_new := case when TG_OP='DELETE' then null else to_jsonb(new) end;
  for v_key in select key from jsonb_object_keys(coalesce(v_old,'{}'::jsonb)||coalesce(v_new,'{}'::jsonb)) as t(key)
  loop
    if (v_old->v_key) is distinct from (v_new->v_key) and v_key not in ('updated_at') then
      insert into public.ppe_catalog_change_log(table_name,record_id,field_name,old_value,new_value,reason,changed_by)
      values(TG_TABLE_NAME,v_id,v_key,v_old->v_key,v_new->v_key,v_reason,auth.uid());
    end if;
  end loop;
  if TG_OP='DELETE' then return old; end if;
  if TG_OP='UPDATE' then new.updated_at:=now(); end if;
  return new;
end $$;

drop trigger if exists ppe_items_guard_audit on public.ppe_items;
create trigger ppe_items_guard_audit before insert or update or delete on public.ppe_items for each row execute function public.ppe_catalog_guard_and_audit();
drop trigger if exists ppe_item_norms_guard_audit on public.ppe_item_norms;
create trigger ppe_item_norms_guard_audit before insert or update or delete on public.ppe_item_norms for each row execute function public.ppe_catalog_guard_and_audit();

create or replace function public.ppe_set_catalog_lock(p_locked boolean)
returns void language plpgsql security invoker set search_path=public as $$
begin
  if public.current_user_role() <> 'admin' then raise exception 'Chỉ Admin được khóa/mở khóa danh mục BHLĐ.'; end if;
  update public.ppe_catalog_settings set is_locked=p_locked,
    unlocked_by=case when p_locked then null else auth.uid() end,
    unlocked_at=case when p_locked then null else now() end,
    updated_at=now() where id=true;
end $$;

create or replace function public.ppe_set_catalog_change_reason(p_reason text)
returns void language plpgsql security invoker set search_path=public as $$
begin
  if public.current_user_role() <> 'admin' then raise exception 'Chỉ Admin được điều chỉnh danh mục BHLĐ.'; end if;
  if nullif(btrim(p_reason),'') is null then raise exception 'Lý do điều chỉnh không được để trống.'; end if;
  perform set_config('app.ppe_change_reason',btrim(p_reason),true);
end $$;

alter table public.ppe_catalog_settings enable row level security;
alter table public.ppe_items enable row level security;
alter table public.ppe_allowance_groups enable row level security;
alter table public.ppe_item_norms enable row level security;
alter table public.ppe_plans enable row level security;
alter table public.ppe_plan_employee_groups enable row level security;
alter table public.ppe_plan_item_snapshots enable row level security;
alter table public.ppe_catalog_change_log enable row level security;

drop policy if exists "authenticated read ppe catalog settings" on public.ppe_catalog_settings;
create policy "authenticated read ppe catalog settings" on public.ppe_catalog_settings for select to authenticated using(true);
drop policy if exists "authenticated read ppe items" on public.ppe_items;
create policy "authenticated read ppe items" on public.ppe_items for select to authenticated using(true);
drop policy if exists "authenticated read ppe groups" on public.ppe_allowance_groups;
create policy "authenticated read ppe groups" on public.ppe_allowance_groups for select to authenticated using(true);
drop policy if exists "authenticated read ppe norms" on public.ppe_item_norms;
create policy "authenticated read ppe norms" on public.ppe_item_norms for select to authenticated using(true);
drop policy if exists "authenticated read ppe plans" on public.ppe_plans;
create policy "authenticated read ppe plans" on public.ppe_plans for select to authenticated using(true);
drop policy if exists "writers manage ppe plans" on public.ppe_plans;
create policy "writers manage ppe plans" on public.ppe_plans for all to authenticated using(public.has_write_access()) with check(public.has_write_access());
drop policy if exists "authenticated read ppe plan employee groups" on public.ppe_plan_employee_groups;
create policy "authenticated read ppe plan employee groups" on public.ppe_plan_employee_groups for select to authenticated using(true);
drop policy if exists "writers manage ppe plan employee groups" on public.ppe_plan_employee_groups;
create policy "writers manage ppe plan employee groups" on public.ppe_plan_employee_groups for all to authenticated using(public.has_write_access()) with check(public.has_write_access());
drop policy if exists "authenticated read ppe snapshots" on public.ppe_plan_item_snapshots;
create policy "authenticated read ppe snapshots" on public.ppe_plan_item_snapshots for select to authenticated using(true);
drop policy if exists "writers manage ppe snapshots" on public.ppe_plan_item_snapshots;
create policy "writers manage ppe snapshots" on public.ppe_plan_item_snapshots for all to authenticated using(public.has_write_access()) with check(public.has_write_access());
drop policy if exists "admins read ppe change log" on public.ppe_catalog_change_log;
create policy "admins read ppe change log" on public.ppe_catalog_change_log for select to authenticated using(public.current_user_role()='admin');

commit;
