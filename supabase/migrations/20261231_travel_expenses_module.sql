-- Travel expenses / reimbursement module.
-- Additive migration: does not modify existing asset, HR or PPE data.
begin;

create table if not exists public.travel_expense_batches (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  period_year integer not null check (period_year between 2000 and 2200),
  period_quarter smallint check (period_quarter between 1 and 4),
  org_unit_name text,
  department_name text,
  status text not null default 'draft' check (status in ('draft','archived')),
  advance_amount bigint not null default 0 check (advance_amount >= 0),
  include_gdd boolean not null default true,
  default_gdd_rate bigint not null default 120000 check (default_gdd_rate >= 0),
  meta jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id) on delete restrict,
  updated_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.travel_expense_invoices (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.travel_expense_batches(id) on delete cascade,
  category text not null check (category in ('food','ticket','hotel')),
  invoice_number text,
  invoice_date date,
  description text not null default '',
  cost_code text,
  subtotal bigint not null default 0 check (subtotal >= 0),
  vat bigint not null default 0 check (vat >= 0),
  total bigint not null default 0 check (total >= 0),
  note text,
  source_filename text,
  source_info text,
  sort_order integer not null default 0,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.travel_expense_travelers (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.travel_expense_batches(id) on delete cascade,
  employee_id uuid,
  full_name text not null,
  days numeric(8,2) not null default 0 check (days >= 0),
  daily_rate bigint not null default 120000 check (daily_rate >= 0),
  sort_order integer not null default 0,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.travel_expense_templates (
  id uuid primary key default gen_random_uuid(),
  label text not null,
  template_data jsonb not null default '{}'::jsonb,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.travel_expense_attachments (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.travel_expense_batches(id) on delete cascade,
  original_filename text not null,
  storage_path text not null unique,
  content_type text,
  file_size bigint not null default 0 check (file_size >= 0),
  source_kind text not null default 'invoice' check (source_kind in ('invoice','supporting','other')),
  uploaded_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table if not exists public.travel_expense_exports (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.travel_expense_batches(id) on delete cascade,
  document_type text not null check (document_type in ('excel','word')),
  original_filename text not null,
  storage_path text not null unique,
  generated_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index if not exists travel_expense_batches_period_idx
  on public.travel_expense_batches(period_year desc, period_quarter desc, updated_at desc);
create index if not exists travel_expense_batches_created_by_idx
  on public.travel_expense_batches(created_by, created_at desc);
create index if not exists travel_expense_invoices_batch_idx
  on public.travel_expense_invoices(batch_id, sort_order, created_at);
create index if not exists travel_expense_travelers_batch_idx
  on public.travel_expense_travelers(batch_id, sort_order, created_at);
create index if not exists travel_expense_attachments_batch_idx
  on public.travel_expense_attachments(batch_id, created_at desc);
create index if not exists travel_expense_exports_batch_idx
  on public.travel_expense_exports(batch_id, created_at desc);

create or replace function public.travel_expense_batch_editable(p_batch_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    public.has_write_access()
    and exists (
      select 1
      from public.travel_expense_batches b
      where b.id = p_batch_id
        and (b.status = 'draft' or public.current_user_role() = 'admin')
    ),
    false
  );
$$;

create or replace function public.travel_expense_set_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists travel_expense_batches_updated_at on public.travel_expense_batches;
create trigger travel_expense_batches_updated_at before update on public.travel_expense_batches
for each row execute function public.travel_expense_set_updated_at();
drop trigger if exists travel_expense_invoices_updated_at on public.travel_expense_invoices;
create trigger travel_expense_invoices_updated_at before update on public.travel_expense_invoices
for each row execute function public.travel_expense_set_updated_at();
drop trigger if exists travel_expense_travelers_updated_at on public.travel_expense_travelers;
create trigger travel_expense_travelers_updated_at before update on public.travel_expense_travelers
for each row execute function public.travel_expense_set_updated_at();
drop trigger if exists travel_expense_templates_updated_at on public.travel_expense_templates;
create trigger travel_expense_templates_updated_at before update on public.travel_expense_templates
for each row execute function public.travel_expense_set_updated_at();

create or replace function public.log_travel_expense_changes()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id text;
begin
  if tg_op = 'DELETE' then
    v_id := old.id::text;
    insert into public.audit_logs(actor_id,table_name,record_id,action,before_data,after_data)
    values(auth.uid(),tg_table_name,v_id,tg_op,to_jsonb(old),null);
    return old;
  else
    v_id := new.id::text;
    insert into public.audit_logs(actor_id,table_name,record_id,action,before_data,after_data)
    values(auth.uid(),tg_table_name,v_id,tg_op,
      case when tg_op = 'UPDATE' then to_jsonb(old) else null end,
      to_jsonb(new));
    return new;
  end if;
end;
$$;

drop trigger if exists travel_expense_batches_audit on public.travel_expense_batches;
create trigger travel_expense_batches_audit after insert or update or delete on public.travel_expense_batches
for each row execute function public.log_travel_expense_changes();
drop trigger if exists travel_expense_invoices_audit on public.travel_expense_invoices;
create trigger travel_expense_invoices_audit after insert or update or delete on public.travel_expense_invoices
for each row execute function public.log_travel_expense_changes();
drop trigger if exists travel_expense_travelers_audit on public.travel_expense_travelers;
create trigger travel_expense_travelers_audit after insert or update or delete on public.travel_expense_travelers
for each row execute function public.log_travel_expense_changes();
drop trigger if exists travel_expense_templates_audit on public.travel_expense_templates;
create trigger travel_expense_templates_audit after insert or update or delete on public.travel_expense_templates
for each row execute function public.log_travel_expense_changes();
drop trigger if exists travel_expense_attachments_audit on public.travel_expense_attachments;
create trigger travel_expense_attachments_audit after insert or update or delete on public.travel_expense_attachments
for each row execute function public.log_travel_expense_changes();
drop trigger if exists travel_expense_exports_audit on public.travel_expense_exports;
create trigger travel_expense_exports_audit after insert or update or delete on public.travel_expense_exports
for each row execute function public.log_travel_expense_changes();

alter table public.travel_expense_batches enable row level security;
alter table public.travel_expense_invoices enable row level security;
alter table public.travel_expense_travelers enable row level security;
alter table public.travel_expense_templates enable row level security;
alter table public.travel_expense_attachments enable row level security;
alter table public.travel_expense_exports enable row level security;

drop policy if exists "travel expense writers read batches" on public.travel_expense_batches;
create policy "travel expense writers read batches" on public.travel_expense_batches
for select to authenticated using (public.has_write_access());
drop policy if exists "travel expense writers create batches" on public.travel_expense_batches;
create policy "travel expense writers create batches" on public.travel_expense_batches
for insert to authenticated with check (public.has_write_access() and created_by = auth.uid());
drop policy if exists "travel expense writers update draft batches" on public.travel_expense_batches;
create policy "travel expense writers update draft batches" on public.travel_expense_batches
for update to authenticated
using (public.has_write_access() and (status = 'draft' or public.current_user_role() = 'admin'))
with check (public.has_write_access() and (status = 'draft' or public.current_user_role() = 'admin'));
drop policy if exists "travel expense admins delete batches" on public.travel_expense_batches;
create policy "travel expense admins delete batches" on public.travel_expense_batches
for delete to authenticated using (public.current_user_role() = 'admin');

drop policy if exists "travel expense writers read invoices" on public.travel_expense_invoices;
create policy "travel expense writers read invoices" on public.travel_expense_invoices
for select to authenticated using (public.has_write_access());
drop policy if exists "travel expense writers insert invoices" on public.travel_expense_invoices;
create policy "travel expense writers insert invoices" on public.travel_expense_invoices
for insert to authenticated with check (public.travel_expense_batch_editable(batch_id) and created_by = auth.uid());
drop policy if exists "travel expense writers update invoices" on public.travel_expense_invoices;
create policy "travel expense writers update invoices" on public.travel_expense_invoices
for update to authenticated using (public.travel_expense_batch_editable(batch_id))
with check (public.travel_expense_batch_editable(batch_id));
drop policy if exists "travel expense writers delete invoices" on public.travel_expense_invoices;
create policy "travel expense writers delete invoices" on public.travel_expense_invoices
for delete to authenticated using (public.travel_expense_batch_editable(batch_id));

drop policy if exists "travel expense writers read travelers" on public.travel_expense_travelers;
create policy "travel expense writers read travelers" on public.travel_expense_travelers
for select to authenticated using (public.has_write_access());
drop policy if exists "travel expense writers insert travelers" on public.travel_expense_travelers;
create policy "travel expense writers insert travelers" on public.travel_expense_travelers
for insert to authenticated with check (public.travel_expense_batch_editable(batch_id) and created_by = auth.uid());
drop policy if exists "travel expense writers update travelers" on public.travel_expense_travelers;
create policy "travel expense writers update travelers" on public.travel_expense_travelers
for update to authenticated using (public.travel_expense_batch_editable(batch_id))
with check (public.travel_expense_batch_editable(batch_id));
drop policy if exists "travel expense writers delete travelers" on public.travel_expense_travelers;
create policy "travel expense writers delete travelers" on public.travel_expense_travelers
for delete to authenticated using (public.travel_expense_batch_editable(batch_id));

drop policy if exists "travel expense writers read templates" on public.travel_expense_templates;
create policy "travel expense writers read templates" on public.travel_expense_templates
for select to authenticated using (public.has_write_access());
drop policy if exists "travel expense writers create templates" on public.travel_expense_templates;
create policy "travel expense writers create templates" on public.travel_expense_templates
for insert to authenticated with check (public.has_write_access() and created_by = auth.uid());
drop policy if exists "travel expense writers update templates" on public.travel_expense_templates;
create policy "travel expense writers update templates" on public.travel_expense_templates
for update to authenticated using (public.has_write_access() and created_by = auth.uid())
with check (public.has_write_access() and created_by = auth.uid());
drop policy if exists "travel expense admins delete templates" on public.travel_expense_templates;
create policy "travel expense admins delete templates" on public.travel_expense_templates
for delete to authenticated using (public.current_user_role() = 'admin');

drop policy if exists "travel expense writers read attachments" on public.travel_expense_attachments;
create policy "travel expense writers read attachments" on public.travel_expense_attachments
for select to authenticated using (public.has_write_access());
drop policy if exists "travel expense writers insert attachments" on public.travel_expense_attachments;
create policy "travel expense writers insert attachments" on public.travel_expense_attachments
for insert to authenticated with check (public.travel_expense_batch_editable(batch_id) and uploaded_by = auth.uid());
drop policy if exists "travel expense admins delete attachments" on public.travel_expense_attachments;
drop policy if exists "travel expense writers delete draft attachments" on public.travel_expense_attachments;
create policy "travel expense writers delete draft attachments" on public.travel_expense_attachments
for delete to authenticated using (public.travel_expense_batch_editable(batch_id));

drop policy if exists "travel expense writers read exports" on public.travel_expense_exports;
create policy "travel expense writers read exports" on public.travel_expense_exports
for select to authenticated using (public.has_write_access());
drop policy if exists "travel expense writers insert exports" on public.travel_expense_exports;
create policy "travel expense writers insert exports" on public.travel_expense_exports
for insert to authenticated with check (public.travel_expense_batch_editable(batch_id) and generated_by = auth.uid());
drop policy if exists "travel expense admins delete exports" on public.travel_expense_exports;
create policy "travel expense admins delete exports" on public.travel_expense_exports
for delete to authenticated using (public.current_user_role() = 'admin');

grant select, insert, update, delete on public.travel_expense_batches,
  public.travel_expense_invoices, public.travel_expense_travelers,
  public.travel_expense_templates, public.travel_expense_attachments,
  public.travel_expense_exports to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'travel-expense-files',
  'travel-expense-files',
  false,
  26214400,
  array[
    'application/pdf',
    'application/xml',
    'text/xml',
    'application/zip',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-excel.sheet.macroEnabled.12',
    'application/vnd.ms-excel',
    'text/csv',
    'text/tab-separated-values',
    'text/plain',
    'image/jpeg',
    'image/png',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'application/octet-stream'
  ]
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "travel expense files read" on storage.objects;
create policy "travel expense files read" on storage.objects
for select to authenticated using (
  bucket_id = 'travel-expense-files'
  and public.has_write_access()
  and exists (
    select 1 from public.travel_expense_batches b
    where b.id::text = split_part(name, '/', 1)
  )
);
drop policy if exists "travel expense files insert" on storage.objects;
create policy "travel expense files insert" on storage.objects
for insert to authenticated with check (
  bucket_id = 'travel-expense-files'
  and public.has_write_access()
  and exists (
    select 1 from public.travel_expense_batches b
    where b.id::text = split_part(name, '/', 1)
      and (b.status = 'draft' or public.current_user_role() = 'admin')
  )
);
drop policy if exists "travel expense files update" on storage.objects;
create policy "travel expense files update" on storage.objects
for update to authenticated using (
  bucket_id = 'travel-expense-files'
  and public.has_write_access()
  and exists (
    select 1 from public.travel_expense_batches b
    where b.id::text = split_part(name, '/', 1)
      and (b.status = 'draft' or public.current_user_role() = 'admin')
  )
) with check (
  bucket_id = 'travel-expense-files'
  and public.has_write_access()
  and exists (
    select 1 from public.travel_expense_batches b
    where b.id::text = split_part(name, '/', 1)
      and (b.status = 'draft' or public.current_user_role() = 'admin')
  )
);
drop policy if exists "travel expense admins delete files" on storage.objects;
drop policy if exists "travel expense writers delete draft files" on storage.objects;
create policy "travel expense writers delete draft files" on storage.objects
for delete to authenticated using (
  bucket_id = 'travel-expense-files'
  and public.has_write_access()
  and exists (
    select 1 from public.travel_expense_batches b
    where b.id::text = split_part(name, '/', 1)
      and (b.status = 'draft' or public.current_user_role() = 'admin')
  )
);

commit;
