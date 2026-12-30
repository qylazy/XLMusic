// Inserted into the local page before the official interactive SDK loads.
// No form data, cookies, or account parameters are passed to the SDK here.
const handler = (() => {
  const post = window.chrome.webview.postMessage.bind(window.chrome.webview);
  const nonce = document.currentScript.nonce;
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
