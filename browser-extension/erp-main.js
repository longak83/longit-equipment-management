(() => {
  "use strict";
  const TARGET = /\/resources\/api\/Employee\/GetAllWithBriefLatest(?:\?|$)/i;
  const EVENT_NAME = "LONGIT_ERP_EMPLOYEE_PREVIEW";
  let lastSignature = "";

  function normalizePayload(raw) {
    const source = Array.isArray(raw) ? raw : (raw && Array.isArray(raw.Data) ? raw.Data : []);
    return source.map((item) => {
      const employee = item && item.Employee ? item.Employee : item || {};
      const career = item && item.Career ? item.Career : {};
      const code = String(employee.Code || "").trim();
      const lastName = String(employee.LastName || "").trim();
      const firstName = String(employee.FirstName || "").trim();
      const fullName = [lastName, firstName].filter(Boolean).join(" ").trim();
      return {
        employee_code: code,
        full_name: fullName,
        org_unit_id: career.CenterId == null ? "" : String(career.CenterId),
        org_unit_name: String(career.Center || "").trim(),
        department_id: career.DepartmentId == null ? "" : String(career.DepartmentId),
        department_name: String(career.Department || "").trim(),
        job_title_id: career.TitleId == null ? "" : String(career.TitleId),
        job_title: String(career.Title || "").trim()
      };
    }).filter((row) => row.employee_code && row.full_name);
  }

  function publish(raw) {
    const rows = normalizePayload(raw);
    if (!rows.length) return;
    const signature = rows.length + ":" + rows[0].employee_code + ":" + rows[rows.length - 1].employee_code;
    if (signature === lastSignature) return;
    lastSignature = signature;
    window.postMessage({
      source: "LONGIT_ERP_BRIDGE",
      type: "EMPLOYEE_PREVIEW",
      payload: { captured_at: new Date().toISOString(), count: rows.length, rows }
    }, location.origin);
  }

  const originalFetch = window.fetch;
  if (typeof originalFetch === "function") {
    window.fetch = function (...args) {
      return originalFetch.apply(this, args).then((response) => {
        try {
          const requestUrl = typeof args[0] === "string" ? args[0] : (args[0] && args[0].url) || "";
          if (TARGET.test(requestUrl)) {
            response.clone().json().then(publish).catch(() => {});
          }
        } catch (_) {}
        return response;
      });
    };
  }

  const originalOpen = XMLHttpRequest.prototype.open;
  const originalSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.open = function (method, url, ...rest) {
    this.__longitErpUrl = String(url || "");
    return originalOpen.call(this, method, url, ...rest);
  };
  XMLHttpRequest.prototype.send = function (...args) {
    if (TARGET.test(this.__longitErpUrl || "")) {
      this.addEventListener("load", function () {
        try {
          const data = this.responseType === "json" ? this.response : JSON.parse(this.responseText);
          publish(data);
        } catch (_) {}
      }, { once: true });
    }
    return originalSend.apply(this, args);
  };
})();