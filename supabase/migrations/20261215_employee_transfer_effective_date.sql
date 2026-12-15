-- Explicit, auditable employee transfers with an effective date and reason.
-- Apply after 20261211_hr_management_foundation.sql and 20261212_hr_integrity_and_assignment_history.sql.

create index if not exists employee_assignment_history_effective_idx
  on public.employee_assignment_history(employee_id, effective_date desc, created_at desc);

create or replace function public.write_employee_assignment_history()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_effective_date date;
  v_change_note text;
begin
  if old.org_unit_id is distinct from new.org_unit_id
     or old.department_id is distinct from new.department_id then
    v_effective_date := coalesce(
      nullif(current_setting('app.employee_assignment_effective_date', true), '')::date,
      current_date
    );
    v_change_note := nullif(current_setting('app.employee_assignment_change_note', true), '');
    insert into public.employee_assignment_history(
      employee_id, from_org_unit_id, to_org_unit_id,
      from_department_id, to_department_id, effective_date,
      change_note, changed_by
    ) values (
      new.id, old.org_unit_id, new.org_unit_id,
      old.department_id, new.department_id, v_effective_date,
      coalesce(v_change_note, 'Ghi nhận tự động khi cập nhật hồ sơ nhân sự'), auth.uid()
    );
  end if;
  return new;
end;
$$;

create or replace function public.ppe_transfer_employee(
  p_employee_id uuid,
  p_to_org_unit_id uuid,
  p_to_department_id uuid,
  p_effective_date date,
  p_change_note text
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_employee public.employees%rowtype;
  v_department_unit uuid;
begin
  if not public.has_write_access() then
    raise exception 'Bạn không có quyền điều chuyển nhân sự.';
  end if;
  if p_effective_date is null then
    raise exception 'Ngày hiệu lực không được để trống.';
  end if;
  if p_effective_date > current_date then
    raise exception 'Ngày hiệu lực không được ở tương lai. Điều chuyển có hiệu lực trong tương lai cần được lập lịch riêng.';
  end if;
  if p_change_note is null or length(trim(p_change_note)) < 3 then
    raise exception 'Vui lòng nhập lý do điều chuyển.';
  end if;

  select * into v_employee
  from public.employees
  where id = p_employee_id
  for update;

  if not found then
    raise exception 'Không tìm thấy hồ sơ nhân viên.';
  end if;

  if not exists (
    select 1 from public.org_units
    where id = p_to_org_unit_id and is_active = true
  ) then
    raise exception 'Đơn vị nhận không tồn tại hoặc đã ngừng hoạt động.';
  end if;

  if p_to_department_id is not null then
    select org_unit_id into v_department_unit
    from public.org_departments
    where id = p_to_department_id and is_active = true;
    if v_department_unit is null then
      raise exception 'Phòng/bộ phận nhận không tồn tại hoặc đã ngừng hoạt động.';
    end if;
    if v_department_unit <> p_to_org_unit_id then
      raise exception 'Phòng/bộ phận nhận không thuộc đơn vị nhận.';
    end if;
  end if;

  if v_employee.org_unit_id = p_to_org_unit_id
     and v_employee.department_id is not distinct from p_to_department_id then
    raise exception 'Nhân viên hiện đã thuộc đơn vị/phòng ban này.';
  end if;

  perform set_config('app.employee_assignment_effective_date', p_effective_date::text, true);
  perform set_config('app.employee_assignment_change_note', trim(p_change_note), true);

  update public.employees
  set org_unit_id = p_to_org_unit_id,
      department_id = p_to_department_id,
      updated_at = now()
  where id = p_employee_id;

  return jsonb_build_object(
    'employee_id', p_employee_id,
    'from_org_unit_id', v_employee.org_unit_id,
    'to_org_unit_id', p_to_org_unit_id,
    'from_department_id', v_employee.department_id,
    'to_department_id', p_to_department_id,
    'effective_date', p_effective_date
  );
end;
$$;

grant execute on function public.ppe_transfer_employee(uuid, uuid, uuid, date, text) to authenticated;
