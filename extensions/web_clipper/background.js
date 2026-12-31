// Manifest V3 service worker saving local clips directly into the browser Downloads folder
// watched by FolioAgent — zero cloud backend, zero telemetry.
chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (!msg || msg.type !== "SAVE_CLIP") return;

  const dataUrl = `data:${msg.mime};base64,${btoa(unescape(encodeURIComponent(msg.content)))}`;
  chrome.downloads.download(
    {
      url: dataUrl,
      filename: msg.fileName,
      saveAs: false,
      conflictAction: "uniquify",
    },
    (downloadId) => {
      if (chrome.runtime.lastError || !downloadId) {
        sendResponse({ ok: false, error: chrome.runtime.lastError?.message || "download failed" });
      } else {
        sendResponse({ ok: true, downloadId });
      }
    }
  );
  return true;
});
