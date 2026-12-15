-- PPE employee roster snapshots and transfer review queue.
-- Apply after HR transfer and PPE plan/catalog migrations.
begin;
create table if not exists public.ppe_plan_employee_snapshots (
 id uuid primary key default gen_random_uuid(),
 plan_id uuid not null references public.ppe_plans(id) on delete cascade,
 employee_id uuid not null references public.employees(id) on delete restrict,
 employee_code_snapshot text not null,
 full_name_snapshot text not null,
 employment_status_snapshot text not null,
 org_unit_id_snapshot uuid,
 org_unit_name_snapshot text not null,
 department_id_snapshot uuid,
 department_name_snapshot text not null,
 ppe_group_code_snapshot text,
 captured_at timestamptz not null default now(),
 capture_source text not null default 'plan_scope_saved'
   check(capture_source in ('plan_scope_saved','migration_baseline')),
 unique(plan_id,employee_id)
);
create index if not exists ppe_plan_employee_snapshots_plan_idx on public.ppe_plan_employee_snapshots(plan_id,department_id_snapshot);
create index if not exists ppe_plan_employee_snapshots_employee_idx on public.ppe_plan_employee_snapshots(employee_id,captured_at desc);
alter table public.ppe_plan_employee_snapshots enable row level security;
drop policy if exists ppe_plan_employee_snapshots_read on public.ppe_plan_employee_snapshots;
create policy ppe_plan_employee_snapshots_read on public.ppe_plan_employee_snapshots for select to authenticated using(auth.uid() is not null);
revoke insert,update,delete on public.ppe_plan_employee_snapshots from anon,authenticated;

create table if not exists public.ppe_plan_transfer_reviews (
 id uuid primary key default gen_random_uuid(),
 plan_id uuid not null references public.ppe_plans(id) on delete cascade,
 employee_id uuid not null references public.employees(id) on delete restrict,
 assignment_history_id uuid not null references public.employee_assignment_history(id) on delete restrict,
 employee_code_snapshot text not null,
 full_name_snapshot text not null,
 from_org_unit_id uuid,
 from_org_unit_name text not null,
 from_department_id uuid,
 from_department_name text not null,
 to_org_unit_id uuid,
 to_org_unit_name text not null,
 to_department_id uuid,
 to_department_name text not null,
 effective_date date not null,
 change_note text not null,
 resolution text check(resolution in ('keep_original','move_to_new_unit','cancel_line')),
 resolution_note text,
 resolved_by uuid references auth.users(id) on delete set null,
 resolved_at timestamptz,
 created_at timestamptz not null default now(),
 unique(plan_id,assignment_history_id)
);
create index if not exists ppe_plan_transfer_reviews_open_idx on public.ppe_plan_transfer_reviews(plan_id,created_at desc) where resolution is null;
alter table public.ppe_plan_transfer_reviews enable row level security;
drop policy if exists ppe_plan_transfer_reviews_read on public.ppe_plan_transfer_reviews;
create policy ppe_plan_transfer_reviews_read on public.ppe_plan_transfer_reviews for select to authenticated using(auth.uid() is not null);
revoke insert,update,delete on public.ppe_plan_transfer_reviews from anon,authenticated;

create or replace function public.ppe_capture_plan_employee_snapshot()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 insert into public.ppe_plan_employee_snapshots(
  plan_id,employee_id,employee_code_snapshot,full_name_snapshot,employment_status_snapshot,
  org_unit_id_snapshot,org_unit_name_snapshot,department_id_snapshot,department_name_snapshot,ppe_group_code_snapshot
 )
 select new.plan_id,e.id,e.employee_code,e.full_name,e.employment_status,e.org_unit_id,
        coalesce(u.name,'Chưa xác định'),e.department_id,coalesce(d.name,'Chưa phân bộ phận'),e.ppe_group_code
 from public.employees e
 join public.org_departments d on d.id=e.department_id and d.ppe_scope_enabled=true
 left join public.org_units u on u.id=e.org_unit_id
 where e.employment_status='active' and e.department_id=new.department_id
 on conflict(plan_id,employee_id) do nothing;
 return new;
end $$;
drop trigger if exists ppe_plan_departments_capture_employee_snapshot on public.ppe_plan_departments;
create trigger ppe_plan_departments_capture_employee_snapshot after insert on public.ppe_plan_departments
for each row execute function public.ppe_capture_plan_employee_snapshot();

-- Existing plans receive a baseline as of migration time, not a reconstructed historical roster.
insert into public.ppe_plan_employee_snapshots(
 plan_id,employee_id,employee_code_snapshot,full_name_snapshot,employment_status_snapshot,
 org_unit_id_snapshot,org_unit_name_snapshot,department_id_snapshot,department_name_snapshot,
 ppe_group_code_snapshot,capture_source
)
select pd.plan_id,e.id,e.employee_code,e.full_name,e.employment_status,e.org_unit_id,
 coalesce(u.name,'Chưa xác định'),e.department_id,coalesce(d.name,pd.department_name_snapshot),
 e.ppe_group_code,'migration_baseline'
from public.ppe_plan_departments pd
join public.ppe_plans p on p.id=pd.plan_id and p.status in('draft','review')
join public.employees e on e.department_id=pd.department_id and e.employment_status='active'
join public.org_departments d on d.id=e.department_id and d.ppe_scope_enabled=true
left join public.org_units u on u.id=e.org_unit_id
on conflict(plan_id,employee_id) do nothing;

create or replace function public.ppe_queue_employee_transfer_review()
returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 insert into public.ppe_plan_transfer_reviews(
  plan_id,employee_id,assignment_history_id,employee_code_snapshot,full_name_snapshot,
  from_org_unit_id,from_org_unit_name,from_department_id,from_department_name,
  to_org_unit_id,to_org_unit_name,to_department_id,to_department_name,effective_date,change_note
 )
 select s.plan_id,s.employee_id,new.id,s.employee_code_snapshot,s.full_name_snapshot,
  new.from_org_unit_id,coalesce(fu.name,s.org_unit_name_snapshot),
  new.from_department_id,coalesce(fd.name,s.department_name_snapshot),
  new.to_org_unit_id,coalesce(tu.name,'Chưa xác định'),
  new.to_department_id,coalesce(td.name,'Chưa phân bộ phận'),
  new.effective_date,coalesce(new.change_note,'Điều chuyển nhân sự')
 from public.ppe_plan_employee_snapshots s
 join public.ppe_plans p on p.id=s.plan_id and p.status in('draft','review')
 left join public.org_units fu on fu.id=new.from_org_unit_id
 left join public.org_departments fd on fd.id=new.from_department_id
 left join public.org_units tu on tu.id=new.to_org_unit_id
 left join public.org_departments td on td.id=new.to_department_id
 where s.employee_id=new.employee_id
  and (s.org_unit_id_snapshot is distinct from new.to_org_unit_id
       or s.department_id_snapshot is distinct from new.to_department_id)
 on conflict(plan_id,assignment_history_id) do nothing;
 return new;
end $$;
drop trigger if exists employee_assignment_history_ppe_review on public.employee_assignment_history;
create trigger employee_assignment_history_ppe_review after insert on public.employee_assignment_history
for each row execute function public.ppe_queue_employee_transfer_review();

create or replace function public.ppe_resolve_plan_transfer_review(p_review_id uuid,p_resolution text,p_note text default null)
returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_plan_id uuid; v_status text;
begin
 if auth.uid() is null or not public.has_write_access() then
  raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được rà soát biến động BHLĐ.';
 end if;
 if p_resolution not in('keep_original','move_to_new_unit','cancel_line') then
  raise exception 'Phương án xử lý không hợp lệ.';
 end if;
 select r.plan_id,p.status into v_plan_id,v_status
 from public.ppe_plan_transfer_reviews r join public.ppe_plans p on p.id=r.plan_id
 where r.id=p_review_id for update of r;
 if v_plan_id is null then raise exception 'Không tìm thấy nội dung cần rà soát.'; end if;
 if v_status not in('draft','review') then raise exception 'Kế hoạch không còn ở trạng thái được rà soát.'; end if;
 update public.ppe_plan_transfer_reviews
 set resolution=p_resolution,resolution_note=nullif(btrim(p_note),''),
     resolved_by=auth.uid(),resolved_at=now()
 where id=p_review_id;
 return v_plan_id;
end $$;
revoke all on function public.ppe_resolve_plan_transfer_review(uuid,text,text) from public,anon;
grant execute on function public.ppe_resolve_plan_transfer_review(uuid,text,text) to authenticated;
commit;