#!/usr/bin/env python3
"""Local model fastpath: trim oversized agent system prompt for a 0.5B CPU model."""
import json
import os
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from socketserver import ThreadingMixIn

UPSTREAM = os.environ.get("FASTPATH_UPSTREAM", "http://127.0.0.1:11436")
PORT = int(os.environ.get("FASTPATH_PORT", "11434"))
TARGET_MODEL = "mox-qwen05-qq"
SHORT_SYSTEM = "你是 MoX 助手，用简体中文简洁回复，不超过 50 字。"


class ThreadedHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _proxy(self):
        length = int(self.headers.get("Content-Length", "0") or 0)
        body = self.rfile.read(length) if length else b""
        if self.command == "POST" and self.path.startswith("/api/chat") and body:
            try:
                obj = json.loads(body.decode("utf-8"))
            except ValueError:
                obj = None
            if obj and obj.get("model", "").split(":")[0] == TARGET_MODEL:
                messages = obj.get("messages") or []
                users = [m for m in messages if m.get("role") == "user"]
                last_user = users[-1] if users else {"role": "user", "content": "你好"}
                obj["messages"] = [
                    {"role": "system", "content": SHORT_SYSTEM},
                    {"role": "user", "content": last_user.get("content", "")},
                ]
                obj.pop("tools", None)
                obj["stream"] = False
                body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        headers = {}
        for h in ("Content-Type", "Accept"):
            v = self.headers.get(h)
            if v:
                headers[h] = v
        req = urllib.request.Request(
            UPSTREAM + self.path,
            data=body if self.command in ("POST", "PUT") else None,
            headers=headers,
            method=self.command,
        )
        try:
            with urllib.request.urlopen(req, timeout=900) as r:
                resp, status = r.read(), r.status
                ctype = r.headers.get("Content-Type", "application/json")
        except urllib.error.HTTPError as e:
            resp, status = e.read(), e.code
            ctype = e.headers.get("Content-Type", "application/json")
        except Exception as e:
            resp, status, ctype = json.dumps({"error": str(e)}).encode("utf-8"), 502, "application/json"
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(resp)))
        self.end_headers()
        self.wfile.write(resp)

    do_GET = do_POST = do_HEAD = do_PUT = do_DELETE = _proxy


ThreadedHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
