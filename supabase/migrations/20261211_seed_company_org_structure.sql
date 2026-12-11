-- Initial organization and department master data based on the supplied company roster.
-- Employee personal records are intentionally NOT stored in the public repository.
insert into public.org_units(code,name,sort_order) values
 ('CQ','Cơ quan Công ty',1),
 ('SG','Xí nghiệp TTTH Sài Gòn',2),
 ('TH','Xí nghiệp TTTH Thuận Hải',3),
 ('PK','Xí nghiệp TTTH Phú Khánh',4)
on conflict (code) do update set name=excluded.name,sort_order=excluded.sort_order;
insert into public.org_departments(org_unit_id,name,sort_order,ppe_scope_enabled)
select u.id,v.name,v.sort_order,true
from public.org_units u
join (values
 ('CQ','Trung tâm GSĐN',1),
 ('CQ','Phòng Tổ chức hành chính',2),
 ('CQ','Phòng Kế hoạch vật tư',3),
 ('CQ','Phòng Kỹ thuật an toàn',4),
 ('CQ','Phòng Tài chính kế toán',5),
 ('CQ','Phòng kinh doanh',6),
 ('CQ','Phòng Tổ chức hành chính (Tổ Bảo vệ)',7),
 ('CQ','Ban điều hành',8),
 ('CQ','Phòng Tổ chức hành chính (Tổ Tài xế)',9),
 ('CQ','Hội đồng quản trị',10),
 ('CQ','Ban kiểm soát',11),
 ('SG','Trạm TTNĐ Sài Gòn',1),
 ('SG','Cung TTTH Sóng Thần',2),
 ('SG','Cung TTTH Trảng Bom',3),
 ('SG','Cung TTTH Sài Gòn',4),
 ('SG','Cung TTTH Gia Ray',5),
 ('SG','Cung TTTH Long Khánh',6),
 ('SG','Trạm Kiểm tu & Thiết bị TTTH',7),
 ('SG','Trạm TTNĐ Sóng Thần',8),
 ('SG','Văn phòng XNSG',9),
 ('TH','Cung TTTH Tháp Chàm',1),
 ('TH','Cung TTTH Ma Lâm',2),
 ('TH','Cung TTTH Cà Ná',3),
 ('TH','Cung TTTH Vĩnh Hảo',4),
 ('TH','Cung TTTH Bình Thuận',5),
 ('TH','Cung TTTH Sông Mao',6),
 ('TH','Cung TTTH Sông Dinh',7),
 ('TH','Trạm TTNĐ Tháp Chàm',8),
 ('TH','Trạm TTNĐ Bình Thuận',9),
 ('TH','Văn phòng XNTH',10),
 ('PK','Cung TTTH Nha Trang',1),
 ('PK','Cung TTTH Giã',2),
 ('PK','Cung TTTH Tuy Hòa',3),
 ('PK','Cung TTTH Ninh Hòa',4),
 ('PK','Cung TTTH Vân Canh',5),
 ('PK','Cung TTTH Chí Thạnh',6),
 ('PK','Cung TTTH Ngã Ba',7),
 ('PK','Cung TTTH Đại Lãnh',8),
 ('PK','Trạm TTNĐ Nha Trang',9),
 ('PK','Trạm TTNĐ Tuy Hòa',10),
 ('PK','Văn phòng XNPK',11),
 ('PK','Trạm Kiểm tu Nha Trang',12)
) as v(org_code,name,sort_order) on v.org_code=u.code
on conflict (org_unit_id,name) do update set sort_order=excluded.sort_order;
