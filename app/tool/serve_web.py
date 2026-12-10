"""本地演示服务器：托管 Flutter Web 构建产物，并把 /api/* 反代到 cycani.org。
仅用于本地截图验证 UI（浏览器同源，避免 CORS）。"""

import http.server
import os
import socketserver
import urllib.error
import urllib.request
from pathlib import Path

ROOT = str(Path(__file__).resolve().parent.parent / "build" / "web")
PORT = 8712
UPSTREAM = "https://www.cycani.org"

HEADERS = {
    "X-App-Name": "cyc_web",
    "X-App-Version": "cycweb",
    "X-Time-Zone": "Asia/Shanghai",
    "Accept": "application/json",
    "User-Agent": (
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 "
        "(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    ),
    "Origin": UPSTREAM,
    "Referer": UPSTREAM + "/",
}


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=ROOT, **kwargs)

    def _proxy(self, method):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        req = urllib.request.Request(UPSTREAM + self.path, data=body, method=method, headers=HEADERS)
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                payload = resp.read()
                status = resp.status
                ctype = resp.headers.get("Content-Type", "application/json")
        except urllib.error.HTTPError as e:
            payload = e.read()
            status = e.code
            ctype = e.headers.get("Content-Type", "application/json")
        except Exception as e:  # noqa: BLE001
            payload = ('{"code":-1,"msg":"proxy error: %s"}' % e).encode()
            status = 502
            ctype = "application/json"
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.path.startswith("/api/"):
            return self._proxy("GET")
        if self.path == "/" or not os.path.splitext(self.path)[1]:
            self.path = "/index.html"
        return super().do_GET()

    def do_POST(self):
        if self.path.startswith("/api/"):
            return self._proxy("POST")
        self.send_error(404)

    def log_message(self, *args):
        pass


socketserver.TCPServer.allow_reuse_address = True
with socketserver.ThreadingTCPServer(("127.0.0.1", PORT), Handler) as httpd:
    print(f"serving {ROOT} on http://127.0.0.1:{PORT}")
    httpd.serve_forever()
