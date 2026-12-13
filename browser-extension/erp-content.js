(() => {
  "use strict";
  window.addEventListener("message", (event) => {
    if (event.source !== window || event.origin !== location.origin) return;
    const message = event.data;
    if (!message || message.source !== "LONGIT_ERP_BRIDGE" || message.type !== "EMPLOYEE_PREVIEW") return;
    const payload = message.payload;
    if (!payload || !Array.isArray(payload.rows)) return;
    chrome.runtime.sendMessage({ type: "ERP_CACHE_PREVIEW", payload }).catch(() => {});
  });
})();