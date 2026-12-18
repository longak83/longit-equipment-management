-- Reconcile PPE norms with the user's original Appendix 27 workbook.
-- Blank cells are authoritative and remove any norm not present below.
-- A 0.5 norm is a group-wide annual half-rate, with employee rotation over two years.
begin;
create temporary table ppe_appendix27_norms(
 item_code text not null, group_code text not null, allowance numeric(12,4) not null,
 cycle_years integer not null, allocation_rule text not null,
 primary key(item_code,group_code)
) on commit drop;
insert into ppe_appendix27_norms values
('PPE-001','GS',1,1,'quarterly'),
('PPE-001','DL',1,1,'quarterly'),
('PPE-001','TT',1,1,'quarterly'),
('PPE-001','TRAM_KTU',1,1,'quarterly'),
('PPE-001','TO_TB_DT',1,1,'quarterly'),
('PPE-001','THU_KHO',1,1,'quarterly'),
('PPE-002','CUNG',2,1,'quarterly'),
('PPE-003','GS',1,1,'quarterly'),
('PPE-003','CUNG',4,1,'quarterly'),
('PPE-003','DL',2,1,'quarterly'),
('PPE-003','TRAM_KTU',1,1,'quarterly'),
('PPE-003','TO_TB_DT',1,1,'quarterly'),
('PPE-003','THU_KHO',1,1,'quarterly'),
('PPE-004','GS',3,1,'quarterly'),
('PPE-004','CUNG',4.5,1,'quarterly'),
('PPE-004','DL',3,1,'quarterly'),
('PPE-004','TT',3,1,'quarterly'),
('PPE-004','DTDB',3,1,'quarterly'),
('PPE-004','TRAM_KTU',3,1,'quarterly'),
('PPE-004','TO_TB_DT',3,1,'quarterly'),
('PPE-004','THU_KHO',3,1,'quarterly'),
('PPE-005','CUNG',12,1,'quarterly'),
('PPE-005','DL',6,1,'quarterly'),
('PPE-005','TRAM_KTU',6,1,'quarterly'),
('PPE-005','TO_TB_DT',6,1,'quarterly'),
('PPE-006','GS',0.5,2,'biennial_rotation'),
('PPE-006','CUNG',1,1,'quarterly'),
('PPE-006','DL',0.5,2,'biennial_rotation'),
('PPE-006','TT',1,1,'quarterly'),
('PPE-006','BAO_VE',1,1,'quarterly'),
('PPE-007','BAO_VE',1,1,'quarterly'),
('PPE-008','DL',1,1,'quarterly'),
('PPE-009','TRAM_KTU',1,1,'quarterly'),
('PPE-009','TO_TB_DT',1,1,'quarterly'),
('PPE-009','THU_KHO',1,1,'quarterly'),
('PPE-010','GS',1,1,'quarterly'),
('PPE-010','CUNG',1,1,'quarterly'),
('PPE-010','DL',1,1,'quarterly'),
('PPE-010','TO_TB_DT',1,1,'quarterly'),
('PPE-011','CUNG',6,1,'quarterly'),
('PPE-011','DL',12,1,'quarterly'),
('PPE-011','TO_TB_DT',12,1,'quarterly'),
('PPE-012','CUNG',1,1,'quarterly'),
('PPE-012','DL',1,1,'quarterly'),
('PPE-013','TT',1,1,'quarterly'),
('PPE-013','DTDB',1,1,'quarterly'),
('PPE-014','TT',1,1,'quarterly'),
('PPE-014','DTDB',1,1,'quarterly'),
('PPE-015','TT',1,1,'quarterly'),
('PPE-016','TO_TB_DT',2,1,'quarterly'),
('PPE-017','DL',1,1,'quarterly'),
('PPE-018','DL',1,1,'quarterly'),
('PPE-019','DL',0.5,2,'biennial_rotation'),
('PPE-020','DL',0.5,2,'biennial_rotation'),
('PPE-022','CUNG',1,1,'quarterly');
create temporary table ppe_catalog_lock_before on commit drop as
select is_locked from public.ppe_catalog_settings where id=true;
update public.ppe_catalog_settings set is_locked=false,updated_at=now() where id=true;
select set_config('app.ppe_change_reason',
 'Đối chiếu theo file Phu_bieu_27_Bao_ho_lao_dong.xlsx do người dùng cung cấp',true);

delete from public.ppe_item_norms n
using public.ppe_items i
where n.item_id=i.id and i.item_code like 'PPE-%'
and not exists(select 1 from ppe_appendix27_norms s where s.item_code=i.item_code and s.group_code=n.group_code);

insert into public.ppe_item_norms(item_id,group_code,allowance,cycle_years,allocation_rule)
select i.id,s.group_code,s.allowance,s.cycle_years,s.allocation_rule
from ppe_appendix27_norms s join public.ppe_items i on i.item_code=s.item_code
on conflict(item_id,group_code) do update
set allowance=excluded.allowance,cycle_years=excluded.cycle_years,
allocation_rule=excluded.allocation_rule,updated_at=now();

do $$
begin
 if (select count(*) from public.ppe_items where item_code between 'PPE-001' and 'PPE-022')<>22 then
  raise exception 'Danh mục BHLĐ phải có đủ 22 mã PPE-001 đến PPE-022.';
 end if;
 if exists(select 1 from ppe_appendix27_norms s left join public.ppe_items i on i.item_code=s.item_code where i.id is null) then
  raise exception 'Có mã mặt hàng Phụ biểu 27 chưa tồn tại trong danh mục.';
 end if;
end $$;
update public.ppe_catalog_settings
set is_locked=(select is_locked from ppe_catalog_lock_before),updated_at=now()
where id=true;
commit;
