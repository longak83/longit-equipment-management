(() => {
  "use strict";
  const section = document.getElementById("employees");
  if (!section || document.getElementById("erpBridgePanel")) return;

  const panel = document.createElement("div");
  panel.id = "erpBridgePanel";
  panel.className = "panel";
  panel.innerHTML = [
    '<div class="panelhead"><div><h3>Đồng bộ nhân sự từ ERP</h3><div class="muted">Kết nối qua tiện ích trình duyệt. Bản thử nghiệm chỉ đọc và xem trước, chưa ghi vào Supabase.</div></div><span class="pill warn" id="erpBridgeStatus">Chưa nhận dữ liệu</span></div>',
    '<div class="notice">Mở ERP ở tab khác, tải lại trang và vào danh sách nhân viên để ERP tải dữ liệu. Sau đó quay lại đây và bấm “Nhận dữ liệu từ ERP”. Tiện ích không lấy hoặc lưu token đăng nhập.</div>',
    '<div class="toolbar"><button class="btn primary" id="erpBridgeReceive" type="button">Nhận dữ liệu từ ERP</button><button class="btn" id="erpBridgeClear" type="button">Xóa dữ liệu xem trước</button><span class="small" id="erpBridgeMeta">Chưa có dữ liệu.</span></div>',
    '<div class="tablewrap" id="erpBridgePreview"><div class="empty">Chưa có dữ liệu xem trước.</div></div>'
  ].join("");
  section.insertBefore(panel, section.firstChild);

  const status = document.getElementById("erpBridgeStatus");
  const meta = document.getElementById("erpBridgeMeta");
  const preview = document.getElementById("erpBridgePreview");
  const receive = document.getElementById("erpBridgeReceive");
  const clear = document.getElementById("erpBridgeClear");
  let pendingId = null;

  function setStatus(text, good) {
    status.textContent = text;
    status.className = good ? "pill" : "pill warn";
  }

  function showPayload(payload) {
    if (!payload || !Array.isArray(payload.rows)) {
      setStatus("Chưa có dữ liệu", false);
      meta.textContent = "Chưa nhận được dữ liệu. Hãy mở danh sách nhân viên trên ERP trước.";
      preview.innerHTML = '<div class="empty">Không tìm thấy dữ liệu API phù hợp trong phiên ERP hiện tại.</div>';
      return;
    }
    const rows = payload.rows.filter((row) => row && row.employee_code && row.full_name);
    setStatus("Đã nhận dữ liệu", true);
    meta.textContent = rows.length + " nhân viên · Lúc " + new Date(payload.captured_at).toLocaleString("vi-VN");
    const table = document.createElement("table");
    const thead = document.createElement("thead");
    const headRow = document.createElement("tr");
    ["Mã NV", "Họ và tên", "Đơn vị", "Phòng ban", "Chức vụ"].forEach((label) => {
      const th = document.createElement("th");
      th.textContent = label;
      headRow.appendChild(th);
    });
    thead.appendChild(headRow);
    table.appendChild(thead);
    const tbody = document.createElement("tbody");
    rows.slice(0, 25).forEach((row) => {
      const tr = document.createElement("tr");
      [row.employee_code, row.full_name, row.org_unit_name, row.department_name, row.job_title].forEach((value) => {
        const td = document.createElement("td");
        td.textContent = String(value || "—");
        tr.appendChild(td);
      });
      tbody.appendChild(tr);
    });
    table.appendChild(tbody);
    preview.replaceChildren(table);
    if (rows.length > 25) {
      const note = document.createElement("div");
      note.className = "small";
      note.style.padding = "10px";
      note.textContent = "Đang hiển thị 25/" + rows.length + " nhân viên. Bản thử nghiệm chưa ghi dữ liệu.";
      preview.appendChild(note);
    }
  }

  window.addEventListener("message", (event) => {
    if (event.source !== window || event.origin !== location.origin) return;
    const message = event.data;
    if (!message || message.source !== "LONGIT_ERP_EXTENSION" || message.type !== "ERP_PREVIEW_RESULT") return;
    if (pendingId && message.requestId !== pendingId) return;
    pendingId = null;
    receive.disabled = false;
    showPayload(message.payload);
  });

  receive.addEventListener("click", () => {
    pendingId = String(Date.now()) + "-" + Math.random().toString(36).slice(2);
    receive.disabled = true;
    setStatus("Đang kiểm tra", false);
    meta.textContent = "Đang yêu cầu tiện ích trình duyệt...";
    window.postMessage({ source: "LONGIT_APP_PAGE", type: "GET_ERP_PREVIEW", requestId: pendingId }, location.origin);
    window.setTimeout(() => {
      if (!pendingId) return;
      pendingId = null;
      receive.disabled = false;
      setStatus("Chưa kết nối tiện ích", false);
      meta.textContent = "Không nhận được phản hồi. Kiểm tra tiện ích đã cài và bật trên website này chưa.";
    }, 8000);
  });

  clear.addEventListener("click", () => {
    pendingId = null;
    preview.innerHTML = '<div class="empty">Đã xóa dữ liệu xem trước trên màn hình.</div>';
    meta.textContent = "Chưa có dữ liệu.";
    setStatus("Chưa nhận dữ liệu", false);
  });
})();