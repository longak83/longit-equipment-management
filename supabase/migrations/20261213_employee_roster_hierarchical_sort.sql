-- Establish a stable organization order for the company-wide employee roster.
-- Cơ quan: governance/leadership, departments, then the monitoring center.
update public.org_departments d
set sort_order = case d.name
  when 'Hội đồng quản trị' then 10
  when 'Ban kiểm soát' then 20
  when 'Ban điều hành' then 30
  when 'Phòng Tổ chức hành chính' then 40
  when 'Phòng Tổ chức hành chính (Tổ Bảo vệ)' then 41
  when 'Phòng Tổ chức hành chính (Tổ Tài xế)' then 42
  when 'Phòng Kế hoạch vật tư' then 50
  when 'Phòng Kỹ thuật an toàn' then 60
  when 'Phòng Tài chính kế toán' then 70
  when 'Phòng kinh doanh' then 80
  when 'Trung tâm GSĐN' then 90
  else 1000 + d.sort_order
end
from public.org_units u
where d.org_unit_id = u.id and u.code = 'CQ';

-- Xí nghiệp: Văn phòng first, then Cung TTTH, Trạm TTNĐ, and specialist/other stations.
with ranked as (
  select d.id,
    case
      when d.name ilike 'Văn phòng%' then 10
      when d.name ilike 'Cung TTTH%' then 100
      when d.name ilike 'Trạm TTNĐ%' then 200
      when d.name ilike 'Trạm Kiểm tu%' then 300
      else 400
    end as category_order,
    row_number() over (
      partition by d.org_unit_id,
        case
          when d.name ilike 'Văn phòng%' then 1
          when d.name ilike 'Cung TTTH%' then 2
          when d.name ilike 'Trạm TTNĐ%' then 3
          when d.name ilike 'Trạm Kiểm tu%' then 4
          else 5
        end
      order by d.name
    ) as within_category
  from public.org_departments d
  join public.org_units u on u.id = d.org_unit_id
  where u.code in ('SG','TH','PK')
)
update public.org_departments d
set sort_order = ranked.category_order + ranked.within_category
from ranked
where d.id = ranked.id;
