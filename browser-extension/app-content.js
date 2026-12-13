(() => {
  "use strict";
  window.addEventListener("message", (event) => {
    if (event.source !== window || event.origin !== location.origin) return;
    const message = event.data;
    if (!message || message.source !== "LONGIT_APP_PAGE" || message.type !== "GET_ERP_PREVIEW") return;
    chrome.runtime.sendMessage({ type: "ERP_GET_PREVIEW" }).then((result) => {
      window.postMessage({
        source: "LONGIT_ERP_EXTENSION",
        type: "ERP_PREVIEW_RESULT",
        requestId: message.requestId,
        payload: result && result.payload ? result.payload : null
      }, location.origin);
    }).catch(() => {
      window.postMessage({
        source: "LONGIT_ERP_EXTENSION",
        type: "ERP_PREVIEW_RESULT",
        requestId: message.requestId,
        payload: null
      }, location.origin);
    });
  });
})();