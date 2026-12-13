-- Save the employee-to-allowance-group mapping for a PPE draft as one atomic operation.
-- Apply after 20261218_ppe_plan_draft_persistence.sql.

begin;

create or replace function public.ppe_save_plan_employee_groups(
  p_plan_id uuid,
  p_assignments jsonb
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_status text;
  v_scope_count integer;
  v_payload_count integer;
  v_distinct_count integer;
  v_saved_count integer;
begin
  if auth.uid() is null or not public.has_write_access() then
    raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được phân nhóm BHLĐ.';
  end if;

  select status into v_status
    from public.ppe_plans
   where id = p_plan_id
   for update;

  if v_status is distinct from 'draft' then
    raise exception 'Chỉ được phân nhóm trong kế hoạch đang ở trạng thái bản nháp.';
  end if;

  if p_assignments is null or jsonb_typeof(p_assignments) <> 'array' then
    raise exception 'Dữ liệu phân nhóm phải là một danh sách.';
  end if;

  select count(*), count(distinct x.employee_id)
    into v_payload_count, v_distinct_count
  from jsonb_to_recordset(p_assignments) as x(employee_id uuid, group_code text);

  if v_payload_count <> v_distinct_count then
    raise exception 'Danh sách có nhân viên bị lặp.';
  end if;

  select count(*)
    into v_scope_count
  from public.employees e
  join public.ppe_plan_departments pd
    on pd.plan_id = p_plan_id
   and pd.department_id = e.department_id
  where e.employment_status = 'active';

  if v_scope_count <> v_payload_count then
    raise exception 'Danh sách nhân viên không khớp phạm vi nhân sự đang làm việc. Hãy tải lại danh sách trước khi lưu.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_assignments) as x(employee_id uuid, group_code text)
    left join public.employees e
      on e.id = x.employee_id
     and e.employment_status = 'active'
    left join public.ppe_plan_departments pd
      on pd.plan_id = p_plan_id
     and pd.department_id = e.department_id
    where e.id is null or pd.department_id is null
  ) then
    raise exception 'Có nhân viên không còn hoạt động hoặc nằm ngoài phạm vi kế hoạch.';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_assignments) as x(employee_id uuid, group_code text)
    left join public.ppe_allowance_groups g on g.group_code = x.group_code
    where x.group_code is not null and g.group_code is null
  ) then
    raise exception 'Có mã nhóm định mức không hợp lệ.';
  end if;

  -- Remove assignments for people no longer inside this plan's current department scope.
  delete from public.ppe_plan_employee_groups pg
   where pg.plan_id = p_plan_id
     and not exists (
       select 1
       from public.employees e
       join public.ppe_plan_departments pd
         on pd.plan_id = p_plan_id
        and pd.department_id = e.department_id
       where e.id = pg.employee_id
     );

  -- Replace assignments for the current active scope; NULL group_code means still unclassified.
  delete from public.ppe_plan_employee_groups pg
   where pg.plan_id = p_plan_id
     and exists (
       select 1
       from public.employees e
       join public.ppe_plan_departments pd
         on pd.plan_id = p_plan_id
        and pd.department_id = e.department_id
       where e.id = pg.employee_id
         and e.employment_status = 'active'
     );

  insert into public.ppe_plan_employee_groups(
    plan_id, employee_id, group_code, assigned_by, assigned_at, confirmed_at
  )
  select p_plan_id, x.employee_id, x.group_code, auth.uid(), now(),
         case when x.group_code is null then null else now() end
  from jsonb_to_recordset(p_assignments) as x(employee_id uuid, group_code text)
  where x.group_code is not null;

  get diagnostics v_saved_count = row_count;
  return v_saved_count;
end;
$$;

revoke all on function public.ppe_save_plan_employee_groups(uuid,jsonb) from public, anon;
grant execute on function public.ppe_save_plan_employee_groups(uuid,jsonb) to authenticated;

commit;
