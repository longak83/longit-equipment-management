const CACHE_KEY = "erpEmployeePreview";
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (message && message.type === "ERP_CACHE_PREVIEW") {
    chrome.storage.session.set({ [CACHE_KEY]: message.payload || null }).then(() => sendResponse({ ok: true }));
    return true;
  }
  if (message && message.type === "ERP_GET_PREVIEW") {
    chrome.storage.session.get(CACHE_KEY).then((result) => {
      sendResponse({ ok: true, payload: result[CACHE_KEY] || null });
    }).catch(() => sendResponse({ ok: false, payload: null }));
    return true;
  }
  if (message && message.type === "ERP_CLEAR_PREVIEW") {
    chrome.storage.session.remove(CACHE_KEY).then(() => sendResponse({ ok: true }));
    return true;
  }
  return false;
});