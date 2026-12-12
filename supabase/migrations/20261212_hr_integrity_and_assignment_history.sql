-- Enforce employee department/unit consistency and write assignment history atomically.
-- Apply after 20261211_hr_management_foundation.sql.
create or replace function public.validate_employee_department_unit()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
declare v_unit_id uuid;
begin
  if new.department_id is not null then
    select org_unit_id into v_unit_id
    from public.org_departments
    where id = new.department_id and is_active = true;
    if v_unit_id is null then
      raise exception 'Phòng/bộ phận không tồn tại hoặc đã ngừng hoạt động.';
    end if;
    if v_unit_id <> new.org_unit_id then
      raise exception 'Phòng/bộ phận không thuộc đơn vị đã chọn.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists employees_validate_department_unit on public.employees;
create trigger employees_validate_department_unit
before insert or update of org_unit_id, department_id
on public.employees
for each row execute function public.validate_employee_department_unit();

create or replace function public.write_employee_assignment_history()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.org_unit_id is distinct from new.org_unit_id
     or old.department_id is distinct from new.department_id then
    insert into public.employee_assignment_history(
      employee_id, from_org_unit_id, to_org_unit_id,
      from_department_id, to_department_id, effective_date,
      change_note, changed_by
    ) values (
      new.id, old.org_unit_id, new.org_unit_id,
      old.department_id, new.department_id, current_date,
      'Ghi nhận tự động khi cập nhật hồ sơ nhân sự', auth.uid()
    );
  end if;
  return new;
end;
$$;

drop trigger if exists employees_assignment_history on public.employees;
create trigger employees_assignment_history
after update of org_unit_id, department_id
on public.employees
for each row execute function public.write_employee_assignment_history();

-- Keep the audit table readable to authenticated users and prevent direct client edits.
drop policy if exists "writers insert employee assignment history" on public.employee_assignment_history;
drop policy if exists "writers manage employee assignment history" on public.employee_assignment_history;
