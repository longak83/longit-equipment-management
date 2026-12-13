/* Admin-only PPE catalog manager. Uses the existing Supabase client/session from index.html. */
(function () {
  'use strict';
  let items = [];
  let norms = [];
  let locked = true;
  const groupNames = [
    ['GS', 'Giám sát'], ['CUNG', 'Cung'], ['DL', 'Điện lực'], ['TT', 'Thông tin'],
    ['DTDB', 'Điện thoại điện báo'], ['TRAM_KTU', 'Trạm Kiểm tu'],
    ['TO_TB_DT', 'Tổ TB-Điện tử'], ['THU_KHO', 'Thủ kho'], ['BAO_VE', 'Bảo vệ']
  ];
  const byId = id => document.getElementById(id);
  const escHtml = value => String(value ?? '').replace(/[&<>"']/g, ch => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
  const fmtMoney = value => value === null || value === undefined || value === '' ? '—' : new Intl.NumberFormat('vi-VN',{maximumFractionDigits:0}).format(Number(value));
  const fmtTime = value => value ? new Date(value).toLocaleString('vi-VN') : '—';

  function requireAdmin() {
    if (typeof isAdmin !== 'function' || !isAdmin() || !client || !session) {
      toast('Chỉ Admin đã đăng nhập mới được quản lý danh mục BHLĐ.');
      return false;
    }
    return true;
  }

  async function loadPpeCatalog() {
    if (!requireAdmin()) return;
    byId('ppeCatalogRows').innerHTML = '<tr><td colspan="8" class="empty">Đang tải danh mục…</td></tr>';
    try {
      const [settingRes,itemRes,normRes,auditRes,lockRes] = await Promise.all([
        client.from('ppe_catalog_settings').select('is_locked').eq('id',true).maybeSingle(),
        client.from('ppe_items').select('*').order('sort_order').order('item_name'),
        client.from('ppe_item_norms').select('*').order('group_code'),
        client.from('ppe_catalog_change_log').select('*').order('changed_at',{ascending:false}).limit(100),
        client.from('ppe_catalog_lock_log').select('*').order('changed_at',{ascending:false}).limit(50)
      ]);
      const failure=settingRes.error||itemRes.error||normRes.error||auditRes.error||lockRes.error;
      if(failure) throw failure;
      locked=settingRes.data?.is_locked!==false;
      items=itemRes.data||[]; norms=normRes.data||[];
      renderCatalog(); renderAudit(auditRes.data||[],lockRes.data||[]);
      byId('ppeCatalogNotice').textContent=items.length
        ? 'Đang có '+items.length+' mặt hàng. Hãy đối chiếu tên, đơn vị, giá và định mức với bảng gốc trước khi lập kế hoạch.'
        : 'Danh mục chưa có mặt hàng. Chưa tự tạo dữ liệu mẫu; cần nhập đúng 22 mặt hàng từ bảng gốc.';
    } catch(error) {
      byId('ppeCatalogRows').innerHTML='<tr><td colspan="8" class="empty">Không tải được danh mục: '+escHtml(error.message||error)+'</td></tr>';
      byId('ppeCatalogNotice').textContent='Có thể migration chưa được áp dụng trên Supabase hoặc quyền đọc chưa sẵn sàng. Chưa chạy SQL nếu chưa có hướng dẫn.';
      toast('Lỗi tải danh mục BHLĐ: '+(error.message||error));
    }
  }

  function renderCatalog() {
    const query=(byId('ppeCatalogSearch').value||'').trim().toLocaleLowerCase('vi-VN');
    const visible=items.filter(item=>!query||[item.item_code,item.item_name,item.unit].join(' ').toLocaleLowerCase('vi-VN').includes(query));
    byId('ppeCatalogLockState').textContent=locked?'Đang khóa':'Đang mở khóa';
    byId('ppeCatalogLockState').className=locked?'pill warn':'pill';
    byId('ppeCatalogLockBtn').textContent=locked?'Mở khóa danh mục':'Khóa danh mục';
    byId('ppeCatalogAddBtn').disabled=locked;
    byId('ppeCatalogRows').innerHTML=visible.map((item,index)=>{
      const count=norms.filter(norm=>norm.item_id===item.id).length;
      return '<tr><td>'+(index+1)+'</td><td>'+escHtml(item.item_code||'—')+'</td><td><b>'+escHtml(item.item_name)+'</b></td><td>'+escHtml(item.unit)+'</td><td>'+fmtMoney(item.default_unit_price)+'</td><td>'+count+'/9</td><td>'+(item.is_active?'<span class="pill">Đang dùng</span>':'<span class="pill bad">Ngừng dùng</span>')+'</td><td><button class="btn ppe-catalog-edit" data-id="'+escHtml(item.id)+'"'+(locked?' disabled':'')+'>Chỉnh sửa</button></td></tr>';
    }).join('')||'<tr><td colspan="8" class="empty">Không có mặt hàng phù hợp.</td></tr>';
    byId('ppeCatalogRows').querySelectorAll('.ppe-catalog-edit').forEach(button=>button.addEventListener('click',()=>openItemEditor(button.dataset.id)));
  }

  function renderAudit(auditRows,lockRows) {
    const combined=[];
    auditRows.forEach(row=>combined.push({at:row.changed_at,type:'Điều chỉnh',record:row.record_id,field:row.table_name+'.'+row.field_name,oldValue:row.old_value,newValue:row.new_value,reason:row.reason,actor:row.changed_by}));
    lockRows.forEach(row=>combined.push({at:row.changed_at,type:row.is_locked?'Khóa danh mục':'Mở khóa danh mục',record:'Danh mục BHLĐ',field:'is_locked',oldValue:row.is_locked?'Mở khóa':'Đang khóa',newValue:row.is_locked?'Đang khóa':'Mở khóa',reason:row.reason,actor:row.changed_by}));
    combined.sort((a,b)=>new Date(b.at)-new Date(a.at));
    byId('ppeCatalogAuditRows').innerHTML=combined.slice(0,100).map(row=>'<tr><td>'+escHtml(fmtTime(row.at))+'</td><td>'+escHtml(row.type)+'</td><td>'+escHtml(row.record)+'</td><td>'+escHtml(row.field)+'</td><td>'+escHtml(JSON.stringify(row.oldValue??'—'))+'</td><td>'+escHtml(JSON.stringify(row.newValue??'—'))+'</td><td>'+escHtml(row.reason||'—')+'</td><td>'+escHtml(row.actor||'—')+'</td></tr>').join('')||'<tr><td colspan="8" class="empty">Chưa có lịch sử điều chỉnh.</td></tr>';
  }

  async function toggleLock() {
    if(!requireAdmin()) return;
    const action=locked?'mở khóa':'khóa';
    const reason=window.prompt('Nhập lý do '+action+' danh mục BHLĐ:');
    if(reason===null) return;
    if(!reason.trim()){toast('Lý do không được để trống.');return;}
    if(!window.confirm('Xác nhận '+action+' danh mục BHLĐ?')) return;
    const button=byId('ppeCatalogLockBtn');button.disabled=true;
    try {
      const {error}=await client.rpc('ppe_set_catalog_lock',{p_locked:!locked,p_reason:reason.trim()});
      if(error) throw error;
      toast('Đã '+action+' danh mục BHLĐ.');await loadPpeCatalog();
    } catch(error) { toast('Không thể '+action+' danh mục: '+(error.message||error)); }
    finally { button.disabled=false; }
  }

  function openItemEditor(itemId) {
    if(!requireAdmin()||locked) return;
    const item=items.find(row=>row.id===itemId)||null;
    const currentNorms=item?norms.filter(row=>row.item_id===item.id):[];
    const overlay=document.createElement('div');overlay.className='modalback show';overlay.id='ppeCatalogEditor';
    const normRows=groupNames.map(([code,name])=>{
      const norm=currentNorms.find(row=>row.group_code===code);
      return '<tr><td>'+escHtml(name)+'</td><td><input class="input" type="number" min="0" step="0.0001" data-norm="'+code+'" value="'+(norm?escHtml(norm.allowance):'')+'" placeholder="Để trống nếu không áp dụng"></td><td><input class="input" type="number" min="1" step="1" data-cycle="'+code+'" value="'+(norm?escHtml(norm.cycle_years):'1')+'"></td><td><select class="input" data-rule="'+code+'"><option value="quarterly"'+(!norm||norm.allocation_rule==='quarterly'?' selected':'')+'>Phân bổ theo quý</option><option value="biennial_rotation"'+(norm?.allocation_rule==='biennial_rotation'?' selected':'')+'>Luân phiên chu kỳ 2 năm</option><option value="manual"'+(norm?.allocation_rule==='manual'?' selected':'')+'>Thủ công</option></select></td></tr>';
    }).join('');
    overlay.innerHTML='<div class="modal" style="width:min(920px,100%)"><h3>'+(item?'Chỉnh sửa mặt hàng BHLĐ':'Thêm mặt hàng BHLĐ')+'</h3><p>Nhập đúng dữ liệu từ bảng giá và bảng định mức đã được duyệt. Các thay đổi được lưu cùng lý do và ghi lịch sử.</p><form id="ppeCatalogForm"><div class="formgrid"><label class="field">Mã mặt hàng<input class="input" name="item_code" maxlength="60" value="'+escHtml(item?.item_code||'')+'"></label><label class="field">Tên mặt hàng<input class="input" name="item_name" required maxlength="200" value="'+escHtml(item?.item_name||'')+'"></label><label class="field">Đơn vị tính<input class="input" name="unit" required maxlength="40" value="'+escHtml(item?.unit||'')+'"></label><label class="field">Đơn giá<input class="input" name="unit_price" type="number" min="0" step="0.01" value="'+(item?.default_unit_price??'')+'"></label><label class="field">Thứ tự hiển thị<input class="input" name="sort_order" type="number" step="1" value="'+(item?.sort_order??0)+'"></label><label class="field">Trạng thái<select class="input" name="is_active"><option value="true"'+(item?.is_active!==false?' selected':'')+'>Đang sử dụng</option><option value="false"'+(item?.is_active===false?' selected':'')+'>Ngừng sử dụng</option></select></label></div><div class="panelhead" style="margin-top:18px"><b>Định mức theo nhóm</b><span class="muted">Để trống nếu nhóm không áp dụng</span></div><div class="tablewrap"><table><thead><tr><th>NHÓM</th><th>ĐỊNH MỨC</th><th>CHU KỲ (NĂM)</th><th>QUY TẮC PHÂN BỔ</th></tr></thead><tbody>'+normRows+'</tbody></table></div><label class="field" style="margin-top:14px">Lý do điều chỉnh<input class="input" name="reason" required maxlength="500" placeholder="Ví dụ: Cập nhật đơn giá theo báo giá nhà cung cấp"></label><div class="modalactions"><button type="button" class="btn" id="ppeCatalogCancel">Hủy</button><button type="submit" class="btn primary">Lưu thay đổi</button></div></form></div>';
    document.body.appendChild(overlay);
    const close=()=>overlay.remove();
    byId('ppeCatalogCancel').addEventListener('click',close);
    overlay.addEventListener('click',event=>{if(event.target===overlay)close();});
    byId('ppeCatalogForm').addEventListener('submit',async event=>{
      event.preventDefault();const form=event.currentTarget;const data=new FormData(form);const reason=String(data.get('reason')||'').trim();
      if(!reason){toast('Vui lòng nhập lý do điều chỉnh.');return;}
      const normPayload=[];
      for(const [code] of groupNames){
        const value=form.querySelector('[data-norm="'+code+'"]').value.trim();if(!value)continue;
        const allowance=Number(value),cycleYears=Number(form.querySelector('[data-cycle="'+code+'"]').value||1);
        if(!Number.isFinite(allowance)||allowance<0||!Number.isInteger(cycleYears)||cycleYears<1){toast('Định mức hoặc chu kỳ không hợp lệ ở nhóm '+code+'.');return;}
        normPayload.push({group_code:code,allowance,cycle_years:cycleYears,allocation_rule:form.querySelector('[data-rule="'+code+'"]').value});
      }
      const changes=[];
      const nextFields={
        'Mã mặt hàng':data.get('item_code')||null,
        'Tên mặt hàng':String(data.get('item_name')||'').trim(),
        'Đơn vị tính':String(data.get('unit')||'').trim(),
        'Đơn giá':data.get('unit_price')===''?null:Number(data.get('unit_price')),
        'Trạng thái':data.get('is_active')==='true'?'Đang sử dụng':'Ngừng sử dụng'
      };
      if(item){
        const oldFields={'Mã mặt hàng':item.item_code||null,'Tên mặt hàng':item.item_name,'Đơn vị tính':item.unit,'Đơn giá':item.default_unit_price,'Trạng thái':item.is_active?'Đang sử dụng':'Ngừng sử dụng'};
        Object.keys(nextFields).forEach(label=>{
          if(String(oldFields[label]??'')!==String(nextFields[label]??'')) changes.push(label+': '+String(oldFields[label]??'—')+' → '+String(nextFields[label]??'—'));
        });
      } else {
        Object.keys(nextFields).forEach(label=>changes.push(label+': — → '+String(nextFields[label]??'—')));
      }
      const oldByGroup=new Map(currentNorms.map(row=>[row.group_code,row]));
      const newByGroup=new Map(normPayload.map(row=>[row.group_code,row]));
      for(const [code,name] of groupNames){
        const oldNorm=oldByGroup.get(code),newNorm=newByGroup.get(code);
        const oldText=oldNorm?oldNorm.allowance+' / '+oldNorm.cycle_years+' năm / '+oldNorm.allocation_rule:'Không áp dụng';
        const newText=newNorm?newNorm.allowance+' / '+newNorm.cycle_years+' năm / '+newNorm.allocation_rule:'Không áp dụng';
        if(oldText!==newText) changes.push('Định mức '+name+': '+oldText+' → '+newText);
      }
      const confirmation=(item?'Xác nhận các thay đổi sau?':'Xác nhận thêm mặt hàng với dữ liệu sau?')+'\\n\\n'+(changes.length?changes.join('\\n'):'Không có thay đổi dữ liệu.')+'\\n\\nLý do: '+reason;
      if(!window.confirm(confirmation)) return;
      const saveButton=form.querySelector('button[type="submit"]');saveButton.disabled=true;
      try {
        const {error}=await client.rpc('ppe_admin_save_catalog_item',{
          p_item_id:item?.id||null,p_item_code:data.get('item_code')||null,
          p_item_name:String(data.get('item_name')||'').trim(),p_unit:String(data.get('unit')||'').trim(),
          p_unit_price:data.get('unit_price')===''?null:Number(data.get('unit_price')),
          p_is_active:data.get('is_active')==='true',p_sort_order:Number(data.get('sort_order')||0),
          p_norms:normPayload,p_reason:reason
        });
        if(error) throw error;close();toast('Đã lưu mặt hàng và định mức.');await loadPpeCatalog();
      } catch(error) {toast('Không lưu được mặt hàng: '+(error.message||error));saveButton.disabled=false;}
    });
  }

  document.addEventListener('DOMContentLoaded',()=>{
    if(byId('ppeCatalogLockBtn')) byId('ppeCatalogLockBtn').addEventListener('click',toggleLock);
    if(byId('ppeCatalogAddBtn')) byId('ppeCatalogAddBtn').addEventListener('click',()=>openItemEditor(null));
    if(byId('ppeCatalogReload')) byId('ppeCatalogReload').addEventListener('click',loadPpeCatalog);
    if(byId('ppeCatalogSearch')) byId('ppeCatalogSearch').addEventListener('input',renderCatalog);
  });
  window.loadPpeCatalog=loadPpeCatalog;
})();
