const LOG_URL = 'http://127.0.0.1:47821/log';

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  fetch(LOG_URL, {
    method: 'POST',
    body: JSON.stringify({ ...msg.entry, site: sender.origin, page: sender.tab?.url }),
  })
    .catch((err) => console.error('Upload Guard: log failed', err))
    .finally(() => sendResponse());
  return true; // keeps the worker alive until the log is written
});
