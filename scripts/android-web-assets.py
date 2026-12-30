#!/usr/bin/env python3
"""Compile the reviewed macOS site readers and verification page for WebView.

No script source is downloaded at runtime. Android reads exactly one pending
result with evaluateJavascript, without exposing a native JavaScript bridge.
"""
from pathlib import Path
import re
import sys

app = Path(__file__).resolve().parents[1] / "apps" / "xl_music"
mac = app / "macos" / "Runner"
windows = app / "windows" / "runner"
reader = (mac / "AccountSiteReader.swift").read_text()
destination = Path(sys.argv[1])
destination.mkdir(exist_ok=True, parents=True)


def script(name):
    start = f'private static let {name} = #"""\n'
    if reader.count(start) != 1:
        raise ValueError(f"Missing account reader {name}")
    return reader.split(start, 1)[1].split('\n  """#', 1)[0]


avatar = script("qqAvatarScript")
visible = avatar + "\n" + script("readerScript")
(destination / "xl_reader.js").write_text(visible)
qq = (windows / "qq_site.js").read_text()
qq = qq.replace("/*XL_VISIBLE_READER*/", visible)
qq = qq.replace("/*XL_QQ_REQUEST*/", avatar + "\n" + script("qqRequestScript"))
qq = qq.replace("window.chrome.webview.postMessage.bind(window.chrome.webview)",
                "(value) => { if (location.href === expected) window[ticket] = value; }")
if "window.chrome.webview" in qq or "window[ticket] = value" not in qq:
    raise ValueError("Invalid QQ reader")
(destination / "xl_qq.js").write_text(qq)

challenge = (mac / "NeteaseVerification.swift").read_text()
html = challenge[challenge.index("<!doctype html>"):challenge.index("</html>")+7]
for name in ("staticHosts", "captchaHosts", "riskHosts", "imageHosts"):
    value = re.search(rf'let {name} = "([^"]+)"', challenge)[1]
    html = html.replace(r"\#(" + name + ")", value)
adapter = (windows / "netease_verification.js").read_text().replace(
    "window.chrome.webview.postMessage.bind(window.chrome.webview)",
    "(value) => { window[nonce] = value; }",
)
html = html.replace(r"\#(nonce)", "__XL_NONCE__").replace(
    "const handler = window.webkit.messageHandlers.neteaseVerification;", adapter,
)
html = html.replace("<head>", '<head><meta name="viewport" content="width=device-width,initial-scale=1">')
if any(part in html for part in (r"\#(", "window.webkit", "window.chrome.webview")) or "window[nonce]" not in html:
    raise ValueError("Unexpected verification template")
(destination / "xl_verify.html").write_text(html)
