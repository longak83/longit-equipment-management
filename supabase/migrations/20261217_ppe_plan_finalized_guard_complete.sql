-- Complete immutability for finalized PPE plans.
-- Apply after 20261215_ppe_catalog_secure_rpcs_and_immutability.sql.

begin;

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
    if tg_op = 'INSERT' then
      if new.status = 'finalized' then
        raise exception 'Không thể tạo trực tiếp kế hoạch BHLĐ ở trạng thái đã chốt.';
      end if;
      return new;
    end if;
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
before insert or update or delete on public.ppe_plans
for each row execute function public.ppe_prevent_finalized_plan_mutation();

drop trigger if exists ppe_plan_snapshots_finalized_guard on public.ppe_plan_item_snapshots;
create trigger ppe_plan_snapshots_finalized_guard
before insert or update or delete on public.ppe_plan_item_snapshots
for each row execute function public.ppe_prevent_finalized_plan_mutation();

drop trigger if exists ppe_plan_employee_groups_finalized_guard on public.ppe_plan_employee_groups;
create trigger ppe_plan_employee_groups_finalized_guard
before insert or update or delete on public.ppe_plan_employee_groups
for each row execute function public.ppe_prevent_finalized_plan_mutation();

commit;
