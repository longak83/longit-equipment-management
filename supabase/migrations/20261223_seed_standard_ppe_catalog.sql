-- Seed the 22 standard PPE items from Appendix 27 / Decision 40/QD-DS.
-- Prices are transcribed from the user's "27 BHLD (Q1)" workbook sheet.
-- Items outside the 22-item standard list are intentionally not seeded.
begin;

alter table public.ppe_items disable trigger ppe_items_guard_audit;
alter table public.ppe_item_norms disable trigger ppe_item_norms_guard_audit;

insert into public.ppe_items(item_code,item_name,unit,default_unit_price,is_active,sort_order) values
 ('PPE-001','Quần áo BHLĐ 12 tháng','Bộ',505000,true,1),
 ('PPE-002','Quần áo BHLĐ 6 tháng','Bộ',505000,true,2),
 ('PPE-003','Giày vải bạt','Đôi',120000,true,3),
 ('PPE-004','Xà phòng','Kg',40000,true,4),
 ('PPE-005','Găng tay vải bạt','Đôi',12000,true,5),
 ('PPE-006','Bộ quần áo mưa','Cái',250000,true,6),
 ('PPE-007','Đèn pin','Cái',55000,true,7),
 ('PPE-008','Găng tay cao su','Đôi',30000,true,8),
 ('PPE-009','Mũ vải','Cái',30000,true,9),
 ('PPE-010','Mũ an toàn công nghiệp','Cái',30000,true,10),
 ('PPE-011','Khẩu trang','Cái',4000,true,11),
 ('PPE-012','Dây da an toàn (cung, nguồn)','Cái',70000,true,12),
 ('PPE-013','Dép xốp','Đôi',50000,true,13),
 ('PPE-014','Áo khoác chống lạnh (dùng chung)','Cái',155000,true,14),
 ('PPE-015','Giày tĩnh điện (dùng chung)','Đôi',550000,true,15),
 ('PPE-016','Kính trắng chống bụi','Cái',15000,true,16),
 ('PPE-017','Ủng cao su','Đôi',70000,true,17),
 ('PPE-018','Yếm chống Axít (dùng chung)','Cái',35000,true,18),
 ('PPE-019','Ủng cách điện','Đôi',350000,true,19),
 ('PPE-020','Găng tay cách điện','Cái',325000,true,20),
 ('PPE-021','Áo phao cứu sinh','Cái',95000,true,21),
 ('PPE-022','Áo phản quang (cung)','Cái',55000,true,22)
on conflict(item_name) do update set
 item_code=excluded.item_code, unit=excluded.unit,
 default_unit_price=coalesce(public.ppe_items.default_unit_price,excluded.default_unit_price),
 is_active=true, sort_order=excluded.sort_order, updated_at=now();

with seed(item_code,group_code,allowance,cycle_years,allocation_rule) as (values
 ('PPE-001','GS',1::numeric,1,'quarterly'),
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
 ('PPE-022','CUNG',1,1,'quarterly')
)
insert into public.ppe_item_norms(item_id,group_code,allowance,cycle_years,allocation_rule)
select i.id,s.group_code,s.allowance,s.cycle_years,s.allocation_rule
from seed s join public.ppe_items i on i.item_code=s.item_code
on conflict(item_id,group_code) do update set
 allowance=excluded.allowance,cycle_years=excluded.cycle_years,
 allocation_rule=excluded.allocation_rule,updated_at=now();

alter table public.ppe_item_norms enable trigger ppe_item_norms_guard_audit;
alter table public.ppe_items enable trigger ppe_items_guard_audit;
commit;
