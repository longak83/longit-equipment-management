/* Longit – Công tác phí. Classic script; reads the shared Supabase client/session from index.html. */
(() => {
  "use strict";

  const API_BASE = String(window.LONGIT_TRAVEL_EXPENSE_API_URL || "").replace(/\/+$/, "");
  const BUCKET = "travel-expense-files";
  const $te = (id) => document.getElementById(id);
  let batches = [];
  let currentBatch = null;
  let invoices = [];
  let travelers = [];
  let attachments = [];
  let exportsList = [];
  let templates = [];
  let activeTab = "overview";
  let editingInvoiceId = null;
  let stagedFiles = [];
  let stagedItems = [];

  const esc = (value) => String(value ?? "").replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  }[c]));
  const money = (value) => new Intl.NumberFormat("vi-VN", { maximumFractionDigits: 0 }).format(Number(value || 0));
  const number = (value) => Number.isFinite(Number(value)) ? Number(value) : 0;
  const canWrite = () => !!session && ["admin", "editor"].includes(currentUserRole) && !!client;
  const isArchived = () => currentBatch?.status === "archived";
  const readOnly = () => !canWrite() || isArchived();
  const defaultMeta = () => ({
    companyLine1: "CÔNG TY CỔ PHẦN THÔNG TIN",
    companyLine2: "TÍN HIỆU ĐƯỜNG SẮT SÀI GÒN",
    bkCode: "BK/01",
    unitFood: "Phòng Tổ chức hành chính",
    unitTravel: "Phòng Kỹ thuật An toàn",
    wordTitle: "GIẤY ĐỀ NGHỊ THANH TOÁN",
    wordRecipient: "Kính gửi: Giám đốc Công ty Cổ phần TTTH ĐS Sài Gòn",
    paymentContent: "",
    wordBasis: "",
    workDetail: "",
    fromDate: "",
    toDate: "",
    dateFood: "",
    dateTravel: "",
    dateWord: "",
    location: "TP. Hồ Chí Minh",
    preparer: "",
    preparerRole: "",
    unitHead: "",
    chiefAcc: "",
    director: ""
  });

  function notify(message) {
    if (typeof toast === "function") toast(message);
    else alert(message);
  }

  function apiUrl(path) {
    if (!API_BASE) throw new Error("Chưa cấu hình URL Travel Expense API. Cần triển khai dịch vụ Python và thiết lập LONGIT_TRAVEL_EXPENSE_API_URL.");
    return API_BASE + path;
  }

  async function apiFetch(path, options) {
    options = options || {};
    if (!session?.access_token) throw new Error("Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.");
    const headers = new Headers(options.headers || {});
    headers.set("Authorization", "Bearer " + session.access_token);
    if (!(options.body instanceof FormData) && options.body && !headers.has("Content-Type")) {
      headers.set("Content-Type", "application/json");
    }
    const response = await fetch(apiUrl(path), Object.assign({}, options, { headers }));
    if (!response.ok) {
      let message = "API xử lý chứng từ trả về lỗi " + response.status;
      try {
        const payload = await response.json();
        message = payload.detail || payload.error || message;
      } catch (_) {}
      throw new Error(message);
    }
    return response;
  }

  function roundLikePython(value) {
    const floor = Math.floor(value);
    const fraction = value - floor;
    if (fraction < 0.5) return floor;
    if (fraction > 0.5) return floor + 1;
    return floor % 2 === 0 ? floor : floor + 1;
  }

  function computeGdd() {
    const groups = new Map();
    let total = 0;
    let daysTotal = 0;
    travelers.forEach((t) => {
      const days = number(t.days);
      const rate = number(t.daily_rate);
      total += roundLikePython(days * rate);
      daysTotal += days;
      const key = days + "|" + rate;
      if (!groups.has(key)) groups.set(key, { count: 0, days, rate });
      groups.get(key).count += 1;
    });
    const ordered = Array.from(groups.values()).sort((a, b) => a.days - b.days || a.rate - b.rate);
    const lines = ordered.map((g) => {
      const d = Number.isInteger(g.days) ? String(g.days) : String(g.days).replace(".", ",");
      return "(" + g.count + "ngx" + d + "x" + money(g.rate).replaceAll(",", ".") + ")";
    });
    return {
      total,
      daysTotal,
      count: travelers.length,
      desc: lines.length ? "Giấy đi đường " + lines.join("\n") : "Giấy đi đường"
    };
  }

  function totals() {
    const food = invoices.filter((x) => x.category === "food").reduce((s, x) => s + number(x.total), 0);
    const transport = invoices.filter((x) => x.category === "ticket" || x.category === "hotel").reduce((s, x) => s + number(x.total), 0);
    const gdd = currentBatch?.include_gdd === false ? 0 : computeGdd().total;
    const total = food + transport + gdd;
    const advance = number(currentBatch?.advance_amount);
    return { food, transport, gdd, travel: transport + gdd, total, advance, difference: advance - total };
  }

  function meta() {
    return Object.assign(defaultMeta(), currentBatch?.meta || {});
  }

  function statusLabel(status) {
    return status === "archived" ? "Lưu trữ" : "Bản nháp";
  }

  function parseInvoiceDate(value) {
    const s = String(value || "").trim();
    if (!s) return null;
    let year, month, day;
    let match = s.match(/^(\d{1,2})[\/-](\d{1,2})[\/-](\d{4})$/);
    if (match) {
      day = Number(match[1]); month = Number(match[2]); year = Number(match[3]);
    } else {
      match = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
      if (!match) return null;
      year = Number(match[1]); month = Number(match[2]); day = Number(match[3]);
    }
    const date = new Date(Date.UTC(year, month - 1, day));
    if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return null;
    return String(year).padStart(4, "0") + "-" + String(month).padStart(2, "0") + "-" + String(day).padStart(2, "0");
  }

  function dateForDisplay(value) {
    if (!value) return "—";
    const d = new Date(String(value).length === 10 ? value + "T00:00:00" : value);
    return Number.isNaN(d.getTime()) ? String(value) : d.toLocaleDateString("vi-VN");
  }

  function safeFileName(value) {
    return String(value || "file").replace(/[^\p{L}\p{N}._-]+/gu, "_").slice(0, 140) || "file";
  }

  async function loadTravelExpenseBatches() {
    const host = $te("travelExpenseList");
    if (!host) return;
    if (!canWrite()) {
      host.innerHTML = '<div class="empty">Đăng nhập bằng Admin hoặc Editor để sử dụng phân hệ Công tác phí.</div>';
      return;
    }
    host.innerHTML = '<div class="empty">Đang tải hồ sơ công tác phí…</div>';
    try {
      const result = await client.from("travel_expense_batches")
        .select("id,title,period_year,period_quarter,org_unit_name,department_name,status,advance_amount,include_gdd,created_at,updated_at")
        .order("updated_at", { ascending: false }).limit(200);
      if (result.error) throw result.error;
      batches = result.data || [];
      renderBatchList();
    } catch (error) {
      host.innerHTML = '<div class="empty">Không tải được hồ sơ: ' + esc(error.message || error) + '</div>';
    }
  }

  function renderBatchList() {
    const host = $te("travelExpenseList");
    if (!host) return;
    const q = String($te("teSearch")?.value || "").trim().toLocaleLowerCase("vi-VN");
    const year = String($te("teYearFilter")?.value || "");
    const filtered = batches.filter((b) => {
      const haystack = [b.title, b.org_unit_name, b.department_name, b.period_year, b.period_quarter].join(" ").toLocaleLowerCase("vi-VN");
      return (!q || haystack.includes(q)) && (!year || String(b.period_year) === year);
    });
    const yearSelect = $te("teYearFilter");
    if (yearSelect) {
      const selectedYear = yearSelect.value;
      const years = Array.from(new Set([new Date().getFullYear(), ...batches.map((b) => Number(b.period_year))]))
        .filter((y) => Number.isInteger(y)).sort((a, b) => b - a);
      yearSelect.innerHTML = '<option value="">Tất cả năm</option>' + years.map((y) => '<option value="' + y + '">' + y + '</option>').join("");
      yearSelect.value = years.includes(Number(selectedYear)) ? selectedYear : "";
    }
    const summary = $te("teListSummary");
    if (summary) summary.textContent = filtered.length + " hồ sơ";
    if (!filtered.length) {
      host.innerHTML = '<div class="empty">Chưa có hồ sơ phù hợp. Bấm “Tạo hồ sơ công tác phí” để bắt đầu.</div>';
      return;
    }
    host.innerHTML = '<div class="tablewrap"><table><thead><tr><th>Hồ sơ / nội dung</th><th>Đơn vị</th><th>Kỳ</th><th>Tạm ứng</th><th>Cập nhật</th><th>Trạng thái</th><th></th></tr></thead><tbody>' +
      filtered.map((b) => '<tr><td><b>' + esc(b.title) + '</b><small class="muted">#' + esc(b.id.slice(0, 8)) + '</small></td><td>' + esc(b.org_unit_name || "—") + '</td><td>Q' + esc(b.period_quarter || "—") + '/' + esc(b.period_year) + '</td><td class="te-number">' + money(b.advance_amount) + '</td><td>' + dateForDisplay(b.updated_at) + '</td><td><span class="pill ' + (b.status === "archived" ? "warn" : "") + '">' + statusLabel(b.status) + '</span></td><td><button class="btn" data-te-open="' + esc(b.id) + '">Mở hồ sơ</button></td></tr>').join("") +
      '</tbody></table></div>';
    host.querySelectorAll("[data-te-open]").forEach((button) => button.addEventListener("click", () => openBatch(button.dataset.teOpen)));
  }

  function openNewBatchForm() {
    if (!canWrite()) return notify("Bạn không có quyền tạo hồ sơ công tác phí.");
    const panel = $te("teNewBatchPanel");
    if (!panel) return;
    panel.classList.remove("hidden");
    $te("teBatchTitle").value = "Thanh toán công tác phí";
    $te("teBatchYear").value = String(new Date().getFullYear());
    $te("teBatchQuarter").value = String(Math.floor(new Date().getMonth() / 3) + 1);
    $te("teBatchOrgUnit").value = "";
    $te("teBatchDepartment").value = "";
    $te("teBatchAdvance").value = "0";
    panel.scrollIntoView({ behavior: "smooth", block: "start" });
  }

  function closeNewBatchForm() {
    $te("teNewBatchPanel")?.classList.add("hidden");
  }

  async function createBatch() {
    if (!canWrite()) return notify("Bạn không có quyền tạo hồ sơ.");
    const title = $te("teBatchTitle").value.trim();
    const year = Number($te("teBatchYear").value);
    const quarter = Number($te("teBatchQuarter").value);
    const advance = Number($te("teBatchAdvance").value);
    if (!title || !Number.isInteger(year) || year < 2000 || year > 2200 || ![1, 2, 3, 4].includes(quarter) || !Number.isFinite(advance) || advance < 0) {
      return notify("Vui lòng nhập tên hồ sơ, năm, quý và tạm ứng hợp lệ.");
    }
    let initialMeta = defaultMeta();
    let includeGdd = true;
    let defaultRate = 120000;
    const previous = await client.from("travel_expense_batches")
      .select("meta,include_gdd,default_gdd_rate")
      .order("updated_at", { ascending: false }).limit(1).maybeSingle();
    if (!previous.error && previous.data) {
      const stableKeys = ["companyLine1","companyLine2","bkCode","unitFood","unitTravel","wordTitle","wordRecipient","preparer","preparerRole","unitHead","chiefAcc","director","location"];
      stableKeys.forEach((key) => {
        if (previous.data.meta && previous.data.meta[key]) initialMeta[key] = previous.data.meta[key];
      });
      includeGdd = previous.data.include_gdd !== false;
      defaultRate = Math.max(0, number(previous.data.default_gdd_rate) || 120000);
    }
    const payload = {
      title, period_year: year, period_quarter: quarter,
      org_unit_name: $te("teBatchOrgUnit").value.trim() || null,
      department_name: $te("teBatchDepartment").value.trim() || null,
      advance_amount: Math.round(advance), include_gdd: includeGdd, default_gdd_rate: defaultRate,
      status: "draft", meta: initialMeta, created_by: session.user.id, updated_by: session.user.id
    };
    const result = await client.from("travel_expense_batches").insert(payload).select().single();
    if (result.error) return notify("Không tạo được hồ sơ: " + result.error.message);
    closeNewBatchForm();
    await loadTravelExpenseBatches();
    await openBatch(result.data.id);
    notify("Đã tạo hồ sơ công tác phí.");
  }

  async function openBatch(id) {
    if (!canWrite()) return notify("Bạn không có quyền xem phân hệ công tác phí.");
    const detail = $te("travelExpenseDetail");
    const list = $te("travelExpenseListPanel");
    if (!detail || !list) return;
    detail.classList.remove("hidden");
    list.classList.add("hidden");
    detail.innerHTML = '<div class="empty">Đang tải hồ sơ…</div>';
    try {
      const results = await Promise.all([
        client.from("travel_expense_batches").select("*").eq("id", id).single(),
        client.from("travel_expense_invoices").select("*").eq("batch_id", id).order("sort_order").order("created_at"),
        client.from("travel_expense_travelers").select("*").eq("batch_id", id).order("sort_order").order("created_at"),
        client.from("travel_expense_attachments").select("*").eq("batch_id", id).order("created_at", { ascending: false }),
        client.from("travel_expense_exports").select("*").eq("batch_id", id).order("created_at", { ascending: false })
      ]);
      results.forEach((result) => { if (result.error) throw result.error; });
      currentBatch = results[0].data;
      invoices = results[1].data || [];
      travelers = results[2].data || [];
      attachments = results[3].data || [];
      exportsList = results[4].data || [];
      editingInvoiceId = null;
      activeTab = "overview";
      renderBatchDetail();
    } catch (error) {
      detail.innerHTML = '<div class="empty">Không mở được hồ sơ: ' + esc(error.message || error) + '</div><button class="btn" id="teBackFromError">Quay lại</button>';
      $te("teBackFromError")?.addEventListener("click", backToBatchList);
    }
  }

  function backToBatchList() {
    currentBatch = null;
    $te("travelExpenseDetail")?.classList.add("hidden");
    $te("travelExpenseListPanel")?.classList.remove("hidden");
    loadTravelExpenseBatches();
  }

  function renderBatchDetail() {
    if (!currentBatch) return;
    const t = totals();
    const detail = $te("travelExpenseDetail");
    detail.innerHTML =
      '<div class="te-detail-head"><div><button class="btn" id="teBackBtn">← Danh sách hồ sơ</button>' +
      '<div class="te-eyebrow">HỒ SƠ CÔNG TÁC PHÍ · Q' + esc(currentBatch.period_quarter) + '/' + esc(currentBatch.period_year) + '</div>' +
      '<h2>' + esc(currentBatch.title) + '</h2><p class="muted">' + esc(currentBatch.org_unit_name || "Chưa chọn đơn vị") + ' · ' + esc(currentBatch.department_name || "Chưa chọn bộ phận") + '</p></div>' +
      '<div class="te-head-actions"><span class="pill ' + (isArchived() ? "warn" : "") + '">' + statusLabel(currentBatch.status) + '</span>' +
      '<button class="btn primary" id="teSaveBatchBtn" ' + (readOnly() ? "disabled" : "") + '>Lưu thông tin</button>' +
      (isAdmin() && !isArchived() ? '<button class="btn danger" id="teArchiveBatchBtn">Lưu trữ hồ sơ</button>' : '') + '</div></div>' +
      '<div class="te-summary-grid">' +
      '<div class="te-stat"><span>TẠM ỨNG</span><b>' + money(t.advance) + ' đ</b></div>' +
      '<div class="te-stat"><span>ĂN UỐNG</span><b>' + money(t.food) + ' đ</b></div>' +
      '<div class="te-stat"><span>CÔNG TÁC PHÍ</span><b>' + money(t.travel) + ' đ</b></div>' +
      '<div class="te-stat"><span>TỔNG CHI</span><b>' + money(t.total) + ' đ</b></div>' +
      '<div class="te-stat ' + (t.difference < 0 ? "is-warning" : "is-good") + '"><span>' + (t.difference > 0 ? "HOÀN ỨNG" : t.difference < 0 ? "CHI BỔ SUNG" : "ĐỐI CHIẾU") + '</span><b>' + money(Math.abs(t.difference)) + ' đ</b></div></div>' +
      '<div class="te-tabs">' +
      '<button class="btn ' + (activeTab === "overview" ? "primary" : "") + '" data-te-tab="overview">Thông tin chung</button>' +
      '<button class="btn ' + (activeTab === "invoices" ? "primary" : "") + '" data-te-tab="invoices">Hóa đơn (' + invoices.length + ')</button>' +
      '<button class="btn ' + (activeTab === "travelers" ? "primary" : "") + '" data-te-tab="travelers">Giấy đi đường (' + travelers.length + ')</button>' +
      '<button class="btn ' + (activeTab === "documents" ? "primary" : "") + '" data-te-tab="documents">Nội dung & người ký</button>' +
      '<button class="btn ' + (activeTab === "files" ? "primary" : "") + '" data-te-tab="files">Chứng từ & xuất file</button></div><div id="teTabContent"></div>';
    $te("teBackBtn").addEventListener("click", backToBatchList);
    $te("teSaveBatchBtn")?.addEventListener("click", saveBatchBasics);
    $te("teArchiveBatchBtn")?.addEventListener("click", archiveBatch);
    detail.querySelectorAll("[data-te-tab]").forEach((button) => button.addEventListener("click", () => {
      activeTab = button.dataset.teTab;
      renderBatchDetail();
    }));
    renderActiveTab();
  }

  function renderActiveTab() {
    const host = $te("teTabContent");
    if (!host || !currentBatch) return;
    if (activeTab === "overview") renderOverview(host);
    else if (activeTab === "invoices") renderInvoices(host);
    else if (activeTab === "travelers") renderTravelers(host);
    else if (activeTab === "documents") renderDocuments(host);
    else renderFiles(host);
  }

  function renderOverview(host) {
    const m = meta();
    const t = totals();
    host.innerHTML =
      '<div class="panel"><div class="panelhead"><div><h3>Thông tin đợt công tác</h3><small class="muted">Mỗi hồ sơ lưu riêng; tạo hồ sơ mới không làm mất dữ liệu cũ.</small></div></div>' +
      '<div class="te-form-grid">' +
      '<label class="field full">Tên hồ sơ<input class="input" id="teTitle" value="' + esc(currentBatch.title) + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Năm<input class="input" type="number" id="teYear" min="2000" max="2200" value="' + esc(currentBatch.period_year) + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Quý<select class="input" id="teQuarter" ' + (readOnly() ? "disabled" : "") + '>' + [1,2,3,4].map((q) => '<option value="' + q + '" ' + (Number(currentBatch.period_quarter) === q ? "selected" : "") + '>Quý ' + q + '</option>').join("") + '</select></label>' +
      '<label class="field">Xí nghiệp / đơn vị<input class="input" id="teOrgUnit" value="' + esc(currentBatch.org_unit_name || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Phòng / bộ phận<input class="input" id="teDepartment" value="' + esc(currentBatch.department_name || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Tiền tạm ứng (đồng)<input class="input" type="number" min="0" id="teAdvance" value="' + number(currentBatch.advance_amount) + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Đơn giá giấy đi đường/ngày<input class="input" type="number" min="0" id="teDefaultRate" value="' + number(currentBatch.default_gdd_rate) + '" ' + (readOnly() ? "disabled" : "") + '></label></div>' +
      '<label class="te-check"><input id="teIncludeGdd" type="checkbox" ' + (currentBatch.include_gdd ? "checked" : "") + ' ' + (readOnly() ? "disabled" : "") + '> Đưa giấy đi đường vào bảng kê công tác phí</label>' +
      '<div class="te-note">Chênh lệch = tạm ứng − tổng chi. Dương là hoàn ứng, âm là cần chi bổ sung.</div></div>' +
      '<div class="panel"><div class="panelhead"><h3>Đối chiếu nhanh</h3></div><div class="te-reconcile">' +
      '<div><span>Tổng chi đã ghi nhận</span><b>' + money(t.total) + ' đ</b></div><div><span>Số tạm ứng</span><b>' + money(t.advance) + ' đ</b></div>' +
      '<div><span>Kết quả</span><b>' + (t.difference > 0 ? "Còn thừa " + money(t.difference) + " đ" : t.difference < 0 ? "Thiếu " + money(-t.difference) + " đ" : "Vừa khớp") + '</b></div></div></div>';
  }

  async function saveBatchBasics() {
    if (!currentBatch || readOnly()) return;
    const year = Number($te("teYear").value);
    const quarter = Number($te("teQuarter").value);
    const advance = Number($te("teAdvance").value);
    const rate = Number($te("teDefaultRate").value);
    if (!Number.isInteger(year) || year < 2000 || year > 2200 || ![1,2,3,4].includes(quarter) ||
        !Number.isFinite(advance) || advance < 0 || !Number.isFinite(rate) || rate < 0) {
      return notify("Năm, quý, tiền tạm ứng hoặc đơn giá không hợp lệ.");
    }
    const payload = {
      title: $te("teTitle").value.trim() || "Hồ sơ công tác phí",
      period_year: year, period_quarter: quarter,
      org_unit_name: $te("teOrgUnit").value.trim() || null,
      department_name: $te("teDepartment").value.trim() || null,
      advance_amount: Math.round(advance), default_gdd_rate: Math.round(rate),
      include_gdd: $te("teIncludeGdd").checked, updated_by: session.user.id
    };
    const result = await client.from("travel_expense_batches").update(payload).eq("id", currentBatch.id).select().single();
    if (result.error) return notify("Không lưu được thông tin hồ sơ: " + result.error.message);
    currentBatch = result.data;
    renderBatchDetail();
    notify("Đã lưu thông tin hồ sơ.");
  }

  async function archiveBatch() {
    if (!currentBatch || !isAdmin() || !confirm("Lưu trữ hồ sơ này? Hồ sơ vẫn được giữ để tra cứu và không còn cho phép chỉnh sửa.")) return;
    const result = await client.from("travel_expense_batches")
      .update({ status: "archived", updated_by: session.user.id }).eq("id", currentBatch.id);
    if (result.error) return notify("Không lưu trữ được hồ sơ: " + result.error.message);
    currentBatch.status = "archived";
    renderBatchDetail();
    await loadTravelExpenseBatches();
    notify("Đã lưu trữ hồ sơ.");
  }

  function renderInvoices(host) {
    const foodTotal = invoices.filter((x) => x.category === "food").reduce((s, x) => s + number(x.total), 0);
    const travelTotal = invoices.filter((x) => x.category !== "food").reduce((s, x) => s + number(x.total), 0);
    host.innerHTML =
      '<div class="panel"><div class="panelhead"><div><h3>Hóa đơn & chứng từ thanh toán</h3><small class="muted">Ăn uống vào Bảng kê 1; vé tàu/xe và khách sạn vào Bảng kê 2.</small></div>' +
      '<div class="te-actions"><button class="btn" id="teOpenImportBtn" ' + (readOnly() ? "disabled" : "") + '>Import nhiều hóa đơn</button><button class="btn primary" id="teNewInvoiceBtn" ' + (readOnly() ? "disabled" : "") + '>＋ Thêm hóa đơn</button></div></div>' +
      '<div class="te-summary-grid te-summary-small"><div class="te-stat"><span>ĂN UỐNG</span><b>' + money(foodTotal) + ' đ</b></div><div class="te-stat"><span>VÉ / KHÁCH SẠN</span><b>' + money(travelTotal) + ' đ</b></div></div>' +
      '<div id="teInvoiceFormHost"></div></div><div class="panel"><div class="panelhead"><h3>Danh sách hóa đơn (' + invoices.length + ')</h3></div><div id="teInvoiceRows"></div></div>' +
      '<div class="panel hidden" id="teImportPanel"><div class="panelhead"><div><h3>Import hóa đơn tự động</h3><small class="muted">PDF, XML, ZIP, Excel, CSV hoặc dán bảng từ Excel.</small></div><button class="btn" id="teCloseImportBtn">Đóng</button></div>' +
      '<div class="te-import-controls"><input class="input" id="teImportFiles" type="file" multiple accept=".pdf,.xml,.zip,.xlsx,.xlsm,.csv,.tsv,.txt"><button class="btn primary" id="teParseFilesBtn">Đọc tệp</button></div>' +
      '<label class="field full">Hoặc dán dữ liệu từ Excel<textarea class="input" id="tePasteInvoices" rows="4" placeholder="Số HĐ | Ngày HĐ | Diễn giải | Tiền hàng | VAT | Cộng | Ghi chú"></textarea></label>' +
      '<button class="btn" id="teParsePasteBtn">Phân tích dữ liệu dán</button><label class="te-check"><input type="checkbox" id="teReplaceInvoices"> Thay thế danh sách hóa đơn hiện tại</label>' +
      '<div id="teImportErrors" class="notice hidden"></div><div id="teImportPreview"></div><button class="btn primary" id="teConfirmImportBtn" disabled>Nạp hóa đơn đã chọn</button></div>';
    $te("teNewInvoiceBtn")?.addEventListener("click", () => { editingInvoiceId = null; renderInvoiceForm(); });
    $te("teOpenImportBtn")?.addEventListener("click", () => { stagedFiles = []; stagedItems = []; $te("teImportPanel").classList.remove("hidden"); renderImportPreview(); });
    $te("teCloseImportBtn")?.addEventListener("click", () => $te("teImportPanel").classList.add("hidden"));
    $te("teParseFilesBtn")?.addEventListener("click", parseSelectedFiles);
    $te("teParsePasteBtn")?.addEventListener("click", parsePastedInvoices);
    $te("teConfirmImportBtn")?.addEventListener("click", confirmImportedInvoices);
    renderInvoiceForm();
    renderInvoiceRows();
  }

  function renderInvoiceForm(invoice) {
    invoice = invoice || null;
    const host = $te("teInvoiceFormHost");
    if (!host) return;
    host.innerHTML =
      '<div class="te-entry-form">' +
      '<label class="field">Phân loại<select class="input" id="teInvCategory" ' + (readOnly() ? "disabled" : "") + '>' +
      '<option value="food" ' + (invoice?.category === "food" ? "selected" : "") + '>Ăn uống</option>' +
      '<option value="ticket" ' + (invoice?.category === "ticket" ? "selected" : "") + '>Vé tàu / xe</option>' +
      '<option value="hotel" ' + (invoice?.category === "hotel" ? "selected" : "") + '>Khách sạn</option></select></label>' +
      '<label class="field">Số hóa đơn<input class="input" id="teInvNumber" value="' + esc(invoice?.invoice_number || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Ngày hóa đơn<input class="input" type="date" id="teInvDate" value="' + esc(invoice?.invoice_date || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field full">Diễn giải<input class="input" id="teInvDescription" value="' + esc(invoice?.description || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Mã chi phí<input class="input" id="teInvCode" value="' + esc(invoice?.cost_code || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Tiền hàng<input class="input" type="number" min="0" id="teInvSubtotal" value="' + (invoice ? number(invoice.subtotal) : "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">VAT<input class="input" type="number" min="0" id="teInvVat" value="' + (invoice ? number(invoice.vat) : "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Tổng cộng<input class="input" type="number" min="0" id="teInvTotal" value="' + (invoice ? number(invoice.total) : "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field full">Ghi chú<input class="input" id="teInvNote" value="' + esc(invoice?.note || "") + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<div class="te-form-actions"><button class="btn primary" id="teSaveInvoiceBtn" ' + (readOnly() ? "disabled" : "") + '>' + (invoice ? "Lưu thay đổi" : "Thêm hóa đơn") + '</button>' +
      (invoice ? '<button class="btn" id="teCancelEditInvoiceBtn">Hủy sửa</button>' : '') + '</div></div>';
    $te("teInvSubtotal")?.addEventListener("input", autoInvoiceTotal);
    $te("teInvVat")?.addEventListener("input", autoInvoiceTotal);
    $te("teSaveInvoiceBtn")?.addEventListener("click", saveInvoiceRecord);
    $te("teCancelEditInvoiceBtn")?.addEventListener("click", () => { editingInvoiceId = null; renderInvoiceForm(); });
  }

  function autoInvoiceTotal() {
    $te("teInvTotal").value = String(Math.round(number($te("teInvSubtotal").value) + number($te("teInvVat").value)));
  }

  async function saveInvoiceRecord() {
    if (!currentBatch || readOnly()) return;
    const category = $te("teInvCategory").value;
    const subtotal = Math.round(number($te("teInvSubtotal").value));
    const vat = Math.round(number($te("teInvVat").value));
    const total = Math.round(number($te("teInvTotal").value || subtotal + vat));
    if (subtotal < 0 || vat < 0 || total <= 0) return notify("Vui lòng nhập tổng tiền hợp lệ.");
    const payload = {
      batch_id: currentBatch.id, category,
      invoice_number: $te("teInvNumber").value.trim() || null,
      invoice_date: $te("teInvDate").value || null,
      description: $te("teInvDescription").value.trim() || (category === "food" ? "Hóa đơn ăn uống" : category === "ticket" ? "Vé tàu/xe" : "Phòng nghỉ"),
      cost_code: $te("teInvCode").value.trim() || null,
      subtotal, vat, total, note: $te("teInvNote").value.trim() || null
    };
    let result;
    if (editingInvoiceId) {
      result = await client.from("travel_expense_invoices").update(payload).eq("id", editingInvoiceId).select().single();
    } else {
      payload.created_by = session.user.id;
      payload.sort_order = invoices.length;
      result = await client.from("travel_expense_invoices").insert(payload).select().single();
    }
    if (result.error) return notify("Không lưu được hóa đơn: " + result.error.message);
    editingInvoiceId = null;
    await reloadBatchChildren();
    activeTab = "invoices";
    renderBatchDetail();
    notify("Đã lưu hóa đơn.");
  }

  function renderInvoiceRows() {
    const host = $te("teInvoiceRows");
    if (!host) return;
    if (!invoices.length) {
      host.innerHTML = '<div class="empty">Chưa có hóa đơn. Có thể thêm thủ công hoặc import nhiều file.</div>';
      return;
    }
    const labels = { food: "Ăn uống", ticket: "Vé tàu / xe", hotel: "Khách sạn" };
    host.innerHTML = '<div class="tablewrap"><table><thead><tr><th>Phân loại</th><th>Số HĐ</th><th>Ngày</th><th>Diễn giải</th><th>Tiền hàng</th><th>VAT</th><th>Tổng</th><th>Nguồn</th><th></th></tr></thead><tbody>' +
      invoices.map((x) => '<tr><td><span class="pill">' + labels[x.category] + '</span></td><td>' + esc(x.invoice_number || "—") + '</td><td>' + dateForDisplay(x.invoice_date) + '</td><td>' + esc(x.description) + '</td><td class="te-number">' + money(x.subtotal) + '</td><td class="te-number">' + money(x.vat) + '</td><td class="te-number"><b>' + money(x.total) + '</b></td><td>' + esc([x.note, x.source_filename].filter(Boolean).join(" · ") || "—") + '</td><td><button class="btn" data-te-edit-inv="' + x.id + '">Sửa</button> <button class="btn danger" data-te-del-inv="' + x.id + '">Xóa</button></td></tr>').join("") +
      '</tbody></table></div>';
    host.querySelectorAll("[data-te-edit-inv]").forEach((button) => button.addEventListener("click", () => {
      const row = invoices.find((x) => x.id === button.dataset.teEditInv);
      if (!row) return;
      editingInvoiceId = row.id;
      renderInvoiceForm(row);
    }));
    host.querySelectorAll("[data-te-del-inv]").forEach((button) => button.addEventListener("click", () => deleteInvoiceRecord(button.dataset.teDelInv)));
    if (readOnly()) host.querySelectorAll("button").forEach((button) => { button.disabled = true; });
  }

  async function deleteInvoiceRecord(id) {
    if (readOnly() || !confirm("Xóa hóa đơn này khỏi hồ sơ?")) return;
    const result = await client.from("travel_expense_invoices").delete().eq("id", id);
    if (result.error) return notify("Không xóa được hóa đơn: " + result.error.message);
    await reloadBatchChildren();
    renderBatchDetail();
  }

  function renderTravelers(host) {
    const gdd = computeGdd();
    host.innerHTML =
      '<div class="panel"><div class="panelhead"><div><h3>Tính giấy đi đường</h3><small class="muted">Tiền mỗi người = số ngày × đơn giá/ngày. Đưa vào Bảng kê Công tác phí khi bật tùy chọn ở Thông tin chung.</small></div><b>' + money(gdd.total) + ' đ</b></div>' +
      '<div class="te-entry-form"><label class="field">Họ tên<input class="input" id="teTravelerName" placeholder="Họ và tên" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Số ngày<input class="input" id="teTravelerDays" type="number" min="0" step="0.5" value="1" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<label class="field">Đơn giá/ngày<input class="input" id="teTravelerRate" type="number" min="0" step="1000" value="' + number(currentBatch.default_gdd_rate) + '" ' + (readOnly() ? "disabled" : "") + '></label>' +
      '<div class="te-form-actions"><button class="btn primary" id="teAddTravelerBtn" ' + (readOnly() ? "disabled" : "") + '>＋ Thêm người</button></div></div>' +
      '<div class="te-note">Tổng ' + gdd.count + ' người · ' + String(gdd.daysTotal).replace(".", ",") + ' ngày · ' + money(gdd.total) + ' đồng</div><div class="te-gdd-desc">' + esc(gdd.desc) + '</div></div>' +
      '<div class="panel"><div class="panelhead"><h3>Danh sách người đi công tác (' + travelers.length + ')</h3></div><div id="teTravelerRows"></div></div>';
    $te("teAddTravelerBtn")?.addEventListener("click", addTravelerRecord);
    renderTravelerRows();
  }

  async function addTravelerRecord() {
    if (readOnly()) return;
    const name = $te("teTravelerName").value.trim();
    const days = Number($te("teTravelerDays").value);
    const rate = Number($te("teTravelerRate").value);
    if (!name || !Number.isFinite(days) || days <= 0 || !Number.isFinite(rate) || rate < 0) return notify("Vui lòng nhập họ tên, số ngày và đơn giá hợp lệ.");
    const result = await client.from("travel_expense_travelers").insert({
      batch_id: currentBatch.id, full_name: name, days, daily_rate: Math.round(rate),
      sort_order: travelers.length, created_by: session.user.id
    });
    if (result.error) return notify("Không thêm được người đi công tác: " + result.error.message);
    await reloadBatchChildren();
    renderBatchDetail();
  }

  function renderTravelerRows() {
    const host = $te("teTravelerRows");
    if (!host) return;
    if (!travelers.length) {
      host.innerHTML = '<div class="empty">Chưa có người đi công tác.</div>';
      return;
    }
    host.innerHTML = '<div class="tablewrap"><table><thead><tr><th>Họ tên</th><th>Số ngày</th><th>Đơn giá/ngày</th><th>Thành tiền</th><th></th></tr></thead><tbody>' +
      travelers.map((x) => '<tr><td><b>' + esc(x.full_name) + '</b></td><td><input class="input te-inline-number" type="number" min="0" step="0.5" value="' + number(x.days) + '" data-te-traveler-days="' + x.id + '"></td><td><input class="input te-inline-number" type="number" min="0" step="1000" value="' + number(x.daily_rate) + '" data-te-traveler-rate="' + x.id + '"></td><td class="te-number"><b>' + money(Math.round(number(x.days) * number(x.daily_rate))) + '</b></td><td><button class="btn danger" data-te-del-traveler="' + x.id + '">Xóa</button></td></tr>').join("") +
      '</tbody></table></div><div class="te-form-actions"><button class="btn primary" id="teSaveTravelersBtn">Lưu thay đổi</button></div>';
    $te("teSaveTravelersBtn")?.addEventListener("click", saveTravelerEdits);
    host.querySelectorAll("[data-te-del-traveler]").forEach((button) => button.addEventListener("click", () => deleteTravelerRecord(button.dataset.teDelTraveler)));
    if (readOnly()) host.querySelectorAll("input,button").forEach((button) => { button.disabled = true; });
  }

  async function saveTravelerEdits() {
    if (readOnly()) return;
    const rows = travelers.map((x) => ({
      id: x.id,
      days: number(document.querySelector('[data-te-traveler-days="' + x.id + '"]')?.value),
      daily_rate: Math.round(number(document.querySelector('[data-te-traveler-rate="' + x.id + '"]')?.value))
    }));
    for (const row of rows) {
      if (row.days < 0 || row.daily_rate < 0) return notify("Số ngày và đơn giá không được âm.");
      const result = await client.from("travel_expense_travelers").update({ days: row.days, daily_rate: row.daily_rate }).eq("id", row.id);
      if (result.error) return notify("Không lưu được thay đổi người đi công tác: " + result.error.message);
    }
    await reloadBatchChildren();
    renderBatchDetail();
    notify("Đã lưu danh sách người đi công tác.");
  }

  async function deleteTravelerRecord(id) {
    if (readOnly() || !confirm("Xóa người này khỏi danh sách giấy đi đường?")) return;
    const result = await client.from("travel_expense_travelers").delete().eq("id", id);
    if (result.error) return notify("Không xóa được người đi công tác: " + result.error.message);
    await reloadBatchChildren();
    renderBatchDetail();
  }

  function renderDocuments(host) {
    const m = meta();
    const fields = [
      ["paymentContent","Nội dung thanh toán","textarea"],["wordBasis","Căn cứ đề nghị","textarea"],["workDetail","Diễn giải thời gian/nội dung công tác","textarea"],
      ["companyLine1","Tên công ty – dòng 1"],["companyLine2","Tên công ty – dòng 2"],["unitFood","Đơn vị – Bảng kê ăn uống / Word"],
      ["unitTravel","Đơn vị – Bảng kê công tác phí"],["wordTitle","Tiêu đề Word"],["wordRecipient","Kính gửi"],
      ["preparer","Người lập / người đề nghị"],["preparerRole","Chức vụ"],["unitHead","Phụ trách đơn vị"],
      ["chiefAcc","Kế toán trưởng"],["director","Giám đốc"],["location","Địa danh"],
      ["fromDate","Công tác từ ngày","date"],["toDate","Đến ngày","date"],["dateFood","Ngày lập Bảng kê ăn uống","date"],
      ["dateTravel","Ngày lập Bảng kê công tác phí","date"],["dateWord","Ngày lập Giấy đề nghị","date"]
    ];
    host.innerHTML =
      '<div class="panel"><div class="panelhead"><div><h3>Nội dung chứng từ</h3><small class="muted">Thông tin lưu cùng hồ sơ; các đợt công tác không dùng chung nội dung người ký.</small></div>' +
      '<button class="btn" id="teSaveTemplateBtn" ' + (readOnly() ? "disabled" : "") + '>Lưu làm mẫu</button></div><div class="te-form-grid">' +
      fields.map(([key, label, type]) => {
        const full = ["paymentContent","wordBasis","workDetail"].includes(key) ? " full" : "";
        if (type === "textarea") return '<label class="field' + full + '">' + label + '<textarea class="input" rows="2" data-te-meta="' + key + '" ' + (readOnly() ? "disabled" : "") + '>' + esc(m[key] || "") + '</textarea></label>';
        return '<label class="field' + full + '">' + label + '<input class="input" type="text" data-te-meta="' + key + '" value="' + esc(m[key] || "") + '" placeholder="' + (type === "date" ? "dd/mm/yyyy hoặc ngày ... tháng ... năm ..." : "") + '" ' + (readOnly() ? "disabled" : "") + '></label>';
      }).join("") +
      '</div><div class="te-form-actions"><button class="btn primary" id="teSaveMetaBtn" ' + (readOnly() ? "disabled" : "") + '>Lưu nội dung & người ký</button></div></div>' +
      '<div class="panel"><div class="panelhead"><h3>Mẫu nội dung đã lưu</h3></div><div id="teTemplateList">Đang tải mẫu…</div></div>';
    $te("teSaveMetaBtn")?.addEventListener("click", saveDocumentMeta);
    $te("teSaveTemplateBtn")?.addEventListener("click", saveDocumentTemplate);
    loadTemplates();
  }

  async function saveDocumentMeta() {
    if (readOnly()) return;
    const m = meta();
    document.querySelectorAll("[data-te-meta]").forEach((el) => { m[el.dataset.teMeta] = el.value; });
    const result = await client.from("travel_expense_batches").update({ meta: m, updated_by: session.user.id }).eq("id", currentBatch.id).select().single();
    if (result.error) return notify("Không lưu được nội dung chứng từ: " + result.error.message);
    currentBatch = result.data;
    renderBatchDetail();
    notify("Đã lưu nội dung và người ký.");
  }

  async function loadTemplates() {
    const host = $te("teTemplateList");
    if (!host) return;
    const result = await client.from("travel_expense_templates").select("*").order("created_at", { ascending: false });
    if (result.error) { host.textContent = "Không tải được mẫu: " + result.error.message; return; }
    templates = result.data || [];
    host.innerHTML = templates.length ? templates.map((x) =>
      '<div class="te-template"><b>' + esc(x.label) + '</b><div><button class="btn" data-te-use-template="' + x.id + '">Áp dụng</button> ' +
      (isAdmin() ? '<button class="btn danger" data-te-delete-template="' + x.id + '">Xóa</button>' : '') + '</div></div>'
    ).join("") : '<div class="empty">Chưa có mẫu nội dung.</div>';
    host.querySelectorAll("[data-te-use-template]").forEach((button) => button.addEventListener("click", () => applyTemplate(button.dataset.teUseTemplate)));
    host.querySelectorAll("[data-te-delete-template]").forEach((button) => button.addEventListener("click", () => deleteTemplate(button.dataset.teDeleteTemplate)));
  }

  async function saveDocumentTemplate() {
    if (readOnly()) return;
    const label = prompt("Đặt tên mẫu nội dung công tác:");
    if (!label?.trim()) return;
    const m = meta();
    document.querySelectorAll("[data-te-meta]").forEach((el) => { m[el.dataset.teMeta] = el.value; });
    const templateData = {
      paymentContent: m.paymentContent, wordBasis: m.wordBasis, workDetail: m.workDetail,
      companyLine1: m.companyLine1, companyLine2: m.companyLine2, unitFood: m.unitFood,
      unitTravel: m.unitTravel, wordTitle: m.wordTitle, wordRecipient: m.wordRecipient,
      preparer: m.preparer, preparerRole: m.preparerRole, unitHead: m.unitHead,
      chiefAcc: m.chiefAcc, director: m.director, location: m.location
    };
    const result = await client.from("travel_expense_templates").insert({
      label: label.trim(), template_data: templateData, created_by: session.user.id
    });
    if (result.error) return notify("Không lưu được mẫu: " + result.error.message);
    loadTemplates();
    notify("Đã lưu mẫu nội dung.");
  }

  async function applyTemplate(id) {
    if (readOnly()) return;
    const template = templates.find((x) => x.id === id);
    if (!template) return;
    const result = await client.from("travel_expense_batches")
      .update({ meta: Object.assign(meta(), template.template_data || {}), updated_by: session.user.id })
      .eq("id", currentBatch.id).select().single();
    if (result.error) return notify("Không áp dụng được mẫu: " + result.error.message);
    currentBatch = result.data;
    renderBatchDetail();
    notify("Đã áp dụng mẫu: " + template.label);
  }

  async function deleteTemplate(id) {
    if (!isAdmin() || !confirm("Xóa mẫu nội dung này?")) return;
    const result = await client.from("travel_expense_templates").delete().eq("id", id);
    if (result.error) return notify("Không xóa được mẫu: " + result.error.message);
    loadTemplates();
  }

  function renderFiles(host) {
    host.innerHTML =
      '<div class="panel"><div class="panelhead"><div><h3>File chứng từ gốc</h3><small class="muted">Tệp gốc được lưu trong kho riêng của Supabase Storage, gắn với đúng hồ sơ.</small></div></div>' +
      '<div class="te-import-controls"><input class="input" type="file" id="teAttachmentFile" multiple accept=".pdf,.xml,.zip,.xlsx,.xlsm,.csv,.docx,.png,.jpg,.jpeg"><button class="btn primary" id="teUploadAttachmentsBtn" ' + (readOnly() ? "disabled" : "") + '>Tải lên chứng từ</button></div>' +
      '<div id="teAttachmentRows">' + (attachments.length ? attachments.map((x) => '<div class="te-file-row"><div><b>' + esc(x.original_filename) + '</b><small>' + money(x.file_size) + ' bytes · ' + new Date(x.created_at).toLocaleString("vi-VN") + '</small></div><button class="btn" data-te-download-attachment="' + x.id + '">Tải xuống</button></div>').join("") : '<div class="empty">Chưa có file đính kèm.</div>') + '</div></div>' +
      '<div class="panel"><div class="panelhead"><div><h3>File đã xuất</h3><small class="muted">Lưu các phiên bản Excel/Word để tra cứu lại.</small></div></div>' +
      '<div id="teExportRows">' + (exportsList.length ? exportsList.map((x) => '<div class="te-file-row"><div><b>' + esc(x.original_filename) + '</b><small>' + (x.document_type === "excel" ? "Excel bảng kê" : "Word giấy đề nghị") + ' · ' + new Date(x.created_at).toLocaleString("vi-VN") + '</small></div><button class="btn" data-te-download-export="' + x.id + '">Tải xuống</button></div>').join("") : '<div class="empty">Chưa xuất file nào.</div>') + '</div></div>' +
      '<div class="panel"><div class="panelhead"><div><h3>Xuất chứng từ</h3><small class="muted">Giữ nguyên mẫu hai sheet Excel và Word theo bản Antigravity.</small></div></div>' +
      '<div class="te-actions"><button class="btn primary" id="teExportExcelBtn" ' + (readOnly() ? "disabled" : "") + '>Xuất Excel (2 sheet)</button><button class="btn primary" id="teExportWordBtn" ' + (readOnly() ? "disabled" : "") + '>Xuất Word – Giấy đề nghị thanh toán</button></div>' +
      (!API_BASE ? '<div class="notice">Chưa cấu hình dịch vụ Python. Chức năng nhập tự động và xuất Word/Excel sẽ hoạt động sau khi triển khai Travel Expense API và cấu hình URL.</div>' : '') + '</div>';
    $te("teUploadAttachmentsBtn")?.addEventListener("click", uploadAttachments);
    $te("teExportExcelBtn")?.addEventListener("click", () => exportDocument("excel"));
    $te("teExportWordBtn")?.addEventListener("click", () => exportDocument("word"));
    host.querySelectorAll("[data-te-download-attachment]").forEach((button) => button.addEventListener("click", () => downloadStoredFile("attachment", button.dataset.teDownloadAttachment)));
    host.querySelectorAll("[data-te-download-export]").forEach((button) => button.addEventListener("click", () => downloadStoredFile("export", button.dataset.teDownloadExport)));
  }

  async function uploadAttachments() {
    if (readOnly()) return;
    const files = Array.from($te("teAttachmentFile").files || []);
    if (!files.length) return notify("Chọn ít nhất một file trước.");
    for (const file of files) {
      if (file.size > 25 * 1024 * 1024) return notify(file.name + " vượt giới hạn 25 MB.");
      const path = currentBatch.id + "/attachments/" + crypto.randomUUID() + "_" + safeFileName(file.name);
      const upload = await client.storage.from(BUCKET).upload(path, file, { contentType: file.type || "application/octet-stream", upsert: false });
      if (upload.error) return notify("Không tải được " + file.name + ": " + upload.error.message);
      const row = await client.from("travel_expense_attachments").insert({
        batch_id: currentBatch.id, original_filename: file.name, storage_path: path,
        content_type: file.type || "application/octet-stream", file_size: file.size,
        source_kind: "supporting", uploaded_by: session.user.id
      });
      if (row.error) {
        await client.storage.from(BUCKET).remove([path]);
        return notify("Không lưu được thông tin file " + file.name + ": " + row.error.message);
      }
    }
    await reloadBatchChildren();
    renderBatchDetail();
    notify("Đã tải lên " + files.length + " file chứng từ.");
  }

  async function downloadStoredFile(kind, id) {
    const rows = kind === "attachment" ? attachments : exportsList;
    const row = rows.find((x) => x.id === id);
    if (!row) return;
    const result = await client.storage.from(BUCKET).download(row.storage_path);
    if (result.error) return notify("Không tải được file: " + result.error.message);
    const url = URL.createObjectURL(result.data);
    const link = document.createElement("a");
    link.href = url;
    link.download = row.original_filename;
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1500);
  }

  async function exportDocument(type) {
    if (readOnly()) return;
    try {
      const payload = {
        meta: meta(),
        invoices: invoices.map((x) => ({
          category: x.category, number: x.invoice_number || "",
          date: x.invoice_date ? x.invoice_date.split("-").reverse().join("/") : "",
          desc: x.description || "", code: x.cost_code || "",
          subtotal: x.subtotal, vat: x.vat, total: x.total, note: x.note || ""
        })),
        travelers: travelers.map((x) => ({ name: x.full_name, days: x.days, rate: x.daily_rate })),
        advanceAmount: currentBatch.advance_amount,
        includeGdd: currentBatch.include_gdd,
        defaultGddRate: currentBatch.default_gdd_rate
      };
      const response = await apiFetch(type === "excel" ? "/api/export/excel" : "/api/export/word", {
        method: "POST", body: JSON.stringify(payload)
      });
      const blob = await response.blob();
      const disposition = response.headers.get("Content-Disposition") || "";
      const match = disposition.match(/filename="([^"]+)"/);
      const filename = match?.[1] || (type === "excel" ? "BangKe_ThanhToan.xlsx" : "GiayDeNghi_ThanhToan.docx");
      const path = currentBatch.id + "/exports/" + crypto.randomUUID() + "_" + safeFileName(filename);
      const upload = await client.storage.from(BUCKET).upload(path, blob, {
        contentType: blob.type || (type === "excel" ?
          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" :
          "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
        upsert: false
      });
      if (upload.error) return notify("Đã tạo file nhưng không lưu được vào kho: " + upload.error.message);
      const row = await client.from("travel_expense_exports").insert({
        batch_id: currentBatch.id, document_type: type, original_filename: filename,
        storage_path: path, generated_by: session.user.id
      });
      if (row.error) {
        await client.storage.from(BUCKET).remove([path]);
        return notify("Không lưu được lịch sử xuất file: " + row.error.message);
      }
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url; a.download = filename; document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1500);
      await reloadBatchChildren();
      renderBatchDetail();
      notify("Đã xuất và lưu " + filename + ".");
    } catch (error) {
      notify("Không xuất được file: " + error.message);
    }
  }

  async function parseSelectedFiles() {
    const files = Array.from($te("teImportFiles").files || []);
    if (!files.length) return notify("Chọn ít nhất một file cần đọc.");
    await parseFiles(files);
  }

  async function parsePastedInvoices() {
    const content = $te("tePasteInvoices").value.trim();
    if (!content) return notify("Dán dữ liệu Excel vào ô trước.");
    const file = new File([content], "pasted.tsv", { type: "text/tab-separated-values" });
    await parseFiles([file]);
  }

  async function parseFiles(files) {
    if (readOnly()) return;
    const errorHost = $te("teImportErrors");
    errorHost.classList.add("hidden");
    errorHost.textContent = "";
    const form = new FormData();
    files.forEach((file) => form.append("files", file, file.name));
    try {
      const response = await apiFetch("/api/import/preview", { method: "POST", body: form });
      const data = await response.json();
      stagedFiles = files;
      stagedItems = (data.items || []).map((x, i) => Object.assign({}, x, { _checked: true, _index: i }));
      if (data.errors?.length) {
        errorHost.textContent = data.errors.join("\n");
        errorHost.classList.remove("hidden");
      }
      renderImportPreview();
      notify("Đã đọc " + stagedItems.length + " dòng hóa đơn. Hãy kiểm tra phân loại trước khi nạp.");
    } catch (error) {
      errorHost.textContent = error.message;
      errorHost.classList.remove("hidden");
    }
  }

  function renderImportPreview() {
    const host = $te("teImportPreview");
    const button = $te("teConfirmImportBtn");
    if (!host || !button) return;
    if (!stagedItems.length) {
      host.innerHTML = '<div class="empty">Chưa có dữ liệu import.</div>';
      button.disabled = true;
      return;
    }
    host.innerHTML = '<div class="tablewrap"><table><thead><tr><th>Chọn</th><th>Phân loại</th><th>Số HĐ</th><th>Ngày</th><th>Diễn giải</th><th>Tiền hàng</th><th>VAT</th><th>Tổng</th><th>Nguồn</th></tr></thead><tbody>' +
      stagedItems.map((x, i) => '<tr><td><input type="checkbox" data-te-import-check="' + i + '" ' + (x._checked ? "checked" : "") + '></td>' +
        '<td><select class="input" data-te-import-category="' + i + '"><option value="food" ' + (x.category === "food" ? "selected" : "") + '>Ăn uống</option>' +
        '<option value="ticket" ' + (x.category === "ticket" ? "selected" : "") + '>Vé tàu/xe</option><option value="hotel" ' + (x.category === "hotel" ? "selected" : "") + '>Khách sạn</option></select></td>' +
        '<td>' + esc(x.number || "") + '</td><td>' + esc(x.date || "") + '</td><td>' + esc(x.desc || "") + '</td>' +
        '<td class="te-number">' + money(x.subtotal) + '</td><td class="te-number">' + money(x.vat) + '</td><td class="te-number"><b>' + money(x.total) + '</b></td>' +
        '<td>' + esc(x.source_filename || x.source_info || "") + '</td></tr>').join("") + '</tbody></table></div>';
    host.querySelectorAll("[data-te-import-check]").forEach((el) => el.addEventListener("change", () => {
      stagedItems[Number(el.dataset.teImportCheck)]._checked = el.checked;
      button.disabled = !stagedItems.some((x) => x._checked);
    }));
    host.querySelectorAll("[data-te-import-category]").forEach((el) => el.addEventListener("change", () => {
      stagedItems[Number(el.dataset.teImportCategory)].category = el.value;
    }));
    button.disabled = !stagedItems.some((x) => x._checked);
  }

  async function confirmImportedInvoices() {
    if (readOnly()) return;
    const selected = stagedItems.filter((x) => x._checked);
    if (!selected.length) return;
    const replace = $te("teReplaceInvoices").checked;
    if (replace && !confirm("Thay thế danh sách hóa đơn hiện tại? Hóa đơn cũ chỉ bị xóa sau khi dữ liệu mới và file gốc đã lưu thành công.")) return;
    const oldIds = replace ? invoices.map((x) => x.id) : [];
    const insertedIds = [];
    const attachmentIds = [];
    const uploadedPaths = [];
    try {
      const payload = selected.map((x, i) => ({
        batch_id: currentBatch.id, category: ["food","ticket","hotel"].includes(x.category) ? x.category : "food",
        invoice_number: x.number || null, invoice_date: parseInvoiceDate(x.date),
        description: x.desc || "", cost_code: x.code || null,
        subtotal: Math.round(number(x.subtotal)), vat: Math.round(number(x.vat)),
        total: Math.round(number(x.total)), note: x.note || null,
        source_filename: x.source_filename || x.source_info || null,
        source_info: x.source_info || null, sort_order: (replace ? 0 : invoices.length) + i,
        created_by: session.user.id
      }));
      const inserted = await client.from("travel_expense_invoices").insert(payload).select("id");
      if (inserted.error) throw inserted.error;
      insertedIds.push(...(inserted.data || []).map((x) => x.id));

      for (const file of stagedFiles) {
        const path = currentBatch.id + "/attachments/" + crypto.randomUUID() + "_" + safeFileName(file.name);
        const upload = await client.storage.from(BUCKET).upload(path, file, { contentType: file.type || "application/octet-stream", upsert: false });
        if (upload.error) throw upload.error;
        uploadedPaths.push(path);
        const row = await client.from("travel_expense_attachments").insert({
          batch_id: currentBatch.id, original_filename: file.name, storage_path: path,
          content_type: file.type || "application/octet-stream", file_size: file.size,
          source_kind: "invoice", uploaded_by: session.user.id
        }).select("id").single();
        if (row.error) throw row.error;
        attachmentIds.push(row.data.id);
      }

      if (oldIds.length) {
        const deleted = await client.from("travel_expense_invoices").delete().in("id", oldIds);
        if (deleted.error) throw new Error("Đã lưu dữ liệu mới nhưng chưa xóa được hóa đơn cũ: " + deleted.error.message);
      }
      stagedItems = [];
      stagedFiles = [];
      await reloadBatchChildren();
      activeTab = "invoices";
      renderBatchDetail();
      notify("Đã nạp " + selected.length + " hóa đơn và lưu file gốc.");
    } catch (error) {
      if (insertedIds.length) await client.from("travel_expense_invoices").delete().in("id", insertedIds);
      if (attachmentIds.length) await client.from("travel_expense_attachments").delete().in("id", attachmentIds);
      if (uploadedPaths.length) await client.storage.from(BUCKET).remove(uploadedPaths);
      await reloadBatchChildren();
      renderBatchDetail();
      notify("Import chưa hoàn tất: " + error.message + ". Hóa đơn cũ được giữ lại nếu thay thế chưa hoàn tất.");
    }
  }

  async function reloadBatchChildren() {
    if (!currentBatch) return;
    const id = currentBatch.id;
    const results = await Promise.all([
      client.from("travel_expense_invoices").select("*").eq("batch_id", id).order("sort_order").order("created_at"),
      client.from("travel_expense_travelers").select("*").eq("batch_id", id).order("sort_order").order("created_at"),
      client.from("travel_expense_attachments").select("*").eq("batch_id", id).order("created_at", { ascending: false }),
      client.from("travel_expense_exports").select("*").eq("batch_id", id).order("created_at", { ascending: false })
    ]);
    results.forEach((result) => { if (result.error) throw result.error; });
    invoices = results[0].data || [];
    travelers = results[1].data || [];
    attachments = results[2].data || [];
    exportsList = results[3].data || [];
  }

  async function importLegacyJson(file) {
    if (!canWrite() || !file) return;
    try {
      const legacy = JSON.parse(await file.text());
      if (!legacy || !Array.isArray(legacy.invoices) || !Array.isArray(legacy.travelers) || !legacy.meta) {
        throw new Error("File JSON không đúng cấu trúc dữ liệu bản Công tác phí local.");
      }
      const m = Object.assign(defaultMeta(), legacy.meta || {});
      const legacyText = [m.paymentContent, m.wordBasis, m.workDetail].join(" ");
      const yearMatch = legacyText.match(/\b(20\d{2})\b/);
      const quarterMatch = legacyText.match(/quý\s*(iv|iii|ii|i|[1-4])/i);
      const quarterNames = { i: 1, ii: 2, iii: 3, iv: 4 };
      const year = yearMatch ? Number(yearMatch[1]) : new Date().getFullYear();
      const quarterToken = quarterMatch ? quarterMatch[1].toLowerCase() : null;
      const quarter = quarterToken ? (quarterNames[quarterToken] || Number(quarterToken)) : Math.floor(new Date().getMonth() / 3) + 1;
      const batchResult = await client.from("travel_expense_batches").insert({
        title: m.paymentContent || "Hồ sơ công tác phí nhập từ bản local",
        period_year: year, period_quarter: quarter,
        status: "draft", advance_amount: Math.max(0, number(legacy.advanceAmount)),
        include_gdd: legacy.includeGdd !== false,
        default_gdd_rate: Math.max(0, number(legacy.defaultGddRate) || 120000),
        meta: m, created_by: session.user.id, updated_by: session.user.id
      }).select().single();
      if (batchResult.error) throw batchResult.error;
      const batch = batchResult.data;
      const invoiceRows = legacy.invoices.map((x, i) => ({
        batch_id: batch.id, category: ["food","ticket","hotel"].includes(x.category) ? x.category : "food",
        invoice_number: x.number || null, invoice_date: parseInvoiceDate(x.date),
        description: x.desc || "", cost_code: x.code || null,
        subtotal: Math.round(number(x.subtotal)), vat: Math.round(number(x.vat)),
        total: Math.round(number(x.total)), note: x.note || null,
        source_info: "Nhập từ file JSON bản local", sort_order: i, created_by: session.user.id
      }));
      if (invoiceRows.length) {
        const result = await client.from("travel_expense_invoices").insert(invoiceRows);
        if (result.error) throw result.error;
      }
      const travelerRows = legacy.travelers.map((x, i) => ({
        batch_id: batch.id, full_name: x.name || "Chưa đặt tên",
        days: number(x.days), daily_rate: Math.max(0, number(x.rate) || number(legacy.defaultGddRate) || 120000),
        sort_order: i, created_by: session.user.id
      }));
      if (travelerRows.length) {
        const result = await client.from("travel_expense_travelers").insert(travelerRows);
        if (result.error) throw result.error;
      }
      for (const template of (legacy.savedTemplates || [])) {
        const result = await client.from("travel_expense_templates").insert({
          label: template.label || "Mẫu nhập từ local",
          template_data: {
            paymentContent: template.paymentContent || "",
            wordBasis: template.wordBasis || "",
            workDetail: template.workDetail || ""
          },
          created_by: session.user.id
        });
        if (result.error) throw result.error;
      }
      await loadTravelExpenseBatches();
      await openBatch(batch.id);
      notify("Đã nhập dữ liệu JSON local thành một hồ sơ mới. File gốc không bị thay đổi.");
    } catch (error) {
      notify("Không nhập được JSON: " + error.message);
    } finally {
      $te("teLegacyJsonInput").value = "";
    }
  }

  async function initTravelExpenses() {
    if (!$te("travelExpenses")) return;
    $te("travelExpensesNav")?.classList.toggle("hidden", !canWrite());
    $te("teNewBatchBtn")?.addEventListener("click", openNewBatchForm);
    $te("teCancelNewBatch")?.addEventListener("click", closeNewBatchForm);
    $te("teCreateBatchBtn")?.addEventListener("click", createBatch);
    $te("teSearch")?.addEventListener("input", renderBatchList);
    $te("teYearFilter")?.addEventListener("change", renderBatchList);
    $te("teLegacyJsonInput")?.addEventListener("change", (event) => importLegacyJson(event.target.files?.[0]));
    if (canWrite()) await loadTravelExpenseBatches();
  }

  window.loadTravelExpenseBatches = loadTravelExpenseBatches;
  window.initTravelExpenses = initTravelExpenses;

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", initTravelExpenses, { once: true });
  } else {
    initTravelExpenses();
  }
})();
