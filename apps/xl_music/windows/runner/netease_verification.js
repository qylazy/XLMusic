// Inserted into the local page before the official interactive SDK loads.
// No form data, cookies, or account parameters are passed to the SDK here.
const handler = (() => {
  const post = window.chrome.webview.postMessage.bind(window.chrome.webview);
  const nonce = document.currentScript.nonce;
  const status = document.createElement('div');
  status.setAttribute('role', 'status');
  status.style.cssText = 'position:fixed;top:12px;left:0;right:0;text-align:center;font:14px system-ui;color:#465366;pointer-events:none';
  status.textContent = navigator.language.startsWith('zh') ? '正在加载网易云安全验证…' : 'Loading NetEase verification…';
  document.body.appendChild(status);
  let interacted = false;
  let ready = false;
  let closed = false;
  for (const type of ['pointerdown', 'click', 'keydown']) {
    document.addEventListener(type, event => {
      if (!closed && event.isTrusted && event.target.closest?.('#captcha')) {
        interacted = true;
      }
    }, true);
  }
  return {
    postMessage({event, validate}) {
      if (closed) return;
      if (event === 'ready' && !ready) {
        ready = true;
        status.remove();
        post(nonce + '|ready');
      } else if (event === 'unavailable') {
        closed = true;
        post(nonce + '|unavailable');
      } else if (event === 'verified' && ready && interacted) {
        closed = true;
        post(nonce + '|verified|' + validate);
      }
    }
  };
})();
