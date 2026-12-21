// Runs in the page's own JS world, before page scripts.
// Uses the synchronous window.prompt() on purpose: the page's event is paused
// while the user decides, so nothing has to be replayed afterwards.
(() => {
  const nativePrompt = window.prompt.bind(window);
  const WARNING =
    '⚠️ WARNING: you are sending data from this laptop.\n' +
    'This is not allowed without a valid reason. This action is logged.';

  // Private channel name shared with bridge.js, so sites can't read the log events.
  const channel = 'ug-' + Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-');
  const announce = () => document.dispatchEvent(new CustomEvent('ug-hello', { detail: channel }));
  document.addEventListener('ug-ask', announce);
  document.addEventListener('ug-ack', () => document.removeEventListener('ug-ask', announce), { once: true });
  announce();

  function report(entry) {
    document.dispatchEvent(new CustomEvent(channel, { detail: JSON.stringify(entry) }));
  }

  function ask(names, via) {
    const shown = names.slice(0, 5).join('\n') + (names.length > 5 ? '\n+' + (names.length - 5) + ' more' : '');
    const question = WARNING + '\n\nFile(s):\n' + shown + '\n\nType a reason to send, or press Cancel:';
    let reason = nativePrompt(question, '');
    while (reason !== null && !reason.trim()) {
      reason = nativePrompt('A reason is required.\n\n' + question, '');
    }
    const allowed = reason !== null;
    report({ action: allowed ? 'sent' : 'cancelled', via, files: names, reason: allowed ? reason.trim() : '' });
    return allowed;
  }

  const names = (files) => Array.from(files, (f) => f.webkitRelativePath || f.name);
  const isFileInput = (n) => n instanceof HTMLInputElement && n.type === 'file';
  const stop = (e) => { e.preventDefault(); e.stopImmediatePropagation(); };

  // --- File picker inputs. The browser fires 'input' then 'change': ask once.
  const seen = new WeakSet();
  const decision = new WeakMap();

  function onPick(e) {
    const el = e.composedPath()[0];
    if (!e.isTrusted || seen.has(e) || !isFileInput(el)) return;
    seen.add(e);
    let ok;
    if (e.type === 'change' && decision.has(el)) {
      ok = decision.get(el);
      decision.delete(el);
    } else {
      if (!el.files.length) return;
      ok = ask(names(el.files), 'picker');
      if (e.type === 'input') decision.set(el, ok);
      if (!ok) el.value = '';
    }
    if (!ok) stop(e);
  }
  window.addEventListener('input', onPick, true);
  window.addEventListener('change', onPick, true);

  // Inputs that are detached or in a shadow root never reach window: hook them directly.
  function hook(el) {
    el.addEventListener('input', onPick, true);
    el.addEventListener('change', onPick, true);
  }
  window.addEventListener('click', (e) => {
    const el = e.composedPath()[0];
    if (isFileInput(el)) hook(el);
  }, true);
  for (const [proto, method] of [
    [HTMLElement.prototype, 'click'],
    [HTMLInputElement.prototype, 'showPicker'],
    [EventTarget.prototype, 'dispatchEvent'],
  ]) {
    const original = proto[method];
    if (!original) continue;
    proto[method] = function (...args) {
      if (isFileInput(this)) hook(this);
      return original.apply(this, args);
    };
  }

  // --- Drag and drop. Drops on a native file input are handled by onPick.
  window.addEventListener('drop', (e) => {
    if (!e.isTrusted || isFileInput(e.composedPath()[0])) return;
    const files = e.dataTransfer?.files;
    if (files?.length && !ask(names(files), 'drop')) stop(e);
  }, true);

  // --- Paste of files or images.
  window.addEventListener('paste', (e) => {
    const files = e.clipboardData?.files;
    if (e.isTrusted && files?.length && !ask(names(files), 'paste')) stop(e);
  }, true);

  // --- File System Access API.
  for (const method of ['showOpenFilePicker', 'showDirectoryPicker']) {
    const original = window[method];
    if (!original) continue;
    window[method] = async function (...args) {
      const result = await original.apply(window, args);
      if (!ask([].concat(result).map((h) => h.name), method)) {
        throw new DOMException('The user aborted a request.', 'AbortError');
      }
      return result;
    };
  }
})();
