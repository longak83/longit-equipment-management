-- Allow Admin/Editor to permanently delete a PPE plan only while it is a draft.
-- Child rows are removed by the existing ON DELETE CASCADE relationships.
begin;

create or replace function public.ppe_delete_plan_draft(p_plan_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_deleted integer;
begin
  if auth.uid() is null or not public.has_write_access() then
    raise exception 'Chỉ Admin hoặc Editor đã đăng nhập mới được xóa bản nháp BHLĐ.';
  end if;

  delete from public.ppe_plans
   where id = p_plan_id
     and status = 'draft';

  get diagnostics v_deleted = row_count;
  if v_deleted = 0 then
    raise exception 'Không tìm thấy bản nháp hoặc kế hoạch đã chuyển khỏi trạng thái Nháp. Không có dữ liệu nào bị xóa.';
  end if;

  return true;
end;
$$;

revoke all on function public.ppe_delete_plan_draft(uuid) from public, anon;
grant execute on function public.ppe_delete_plan_draft(uuid) to authenticated;

commit;
