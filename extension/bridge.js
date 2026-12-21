// Isolated world: passes log entries from guard.js to the service worker.
document.addEventListener('ug-hello', (hello) => {
  document.addEventListener(hello.detail, (e) => {
    chrome.runtime.sendMessage({ entry: JSON.parse(e.detail) }).catch(() => {});
  });
  document.dispatchEvent(new CustomEvent('ug-ack'));
}, { once: true });
document.dispatchEvent(new CustomEvent('ug-ask'));
