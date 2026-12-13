-- Store PPE allowance group as a durable employee attribute, not a per-quarter plan choice.
begin;
alter table public.employees
  add column if not exists ppe_group_code text references public.ppe_allowance_groups(group_code) on update cascade on delete set null;

with latest as (
  select distinct on (employee_id) employee_id, group_code
  from public.ppe_plan_employee_groups
  order by employee_id, assigned_at desc, id desc
)
update public.employees e
set ppe_group_code = latest.group_code
from latest
where latest.employee_id = e.id
  and e.ppe_group_code is null;

create index if not exists employees_ppe_group_code_idx
  on public.employees(ppe_group_code)
  where ppe_group_code is not null;
commit;
