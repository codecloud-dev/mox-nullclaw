#!/usr/bin/env python3
"""离线验证 NullClaw -> Ollama provider 链路的最小 HTTP 桩服务。

仅用于本地无 Ollama 时验证请求格式与响应消费；生产环境直接连接真实 Ollama。
"""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL = "mox-qwen05"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        print("[stub]", self.command, self.path, flush=True)

    def do_GET(self):
        if self.path == "/api/tags":
            body = json.dumps({"models": [{"name": MODEL, "model": MODEL, "size": 392000000}]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_error(404)

    def do_POST(self):
        if self.path != "/api/chat":
            self.send_error(404)
            return
        n = int(self.headers.get("Content-Length", "0"))
        req = json.loads(self.rfile.read(n).decode("utf-8"))
        print("[stub] model=%s stream=%s messages=%d" % (
            req.get("model"), req.get("stream"), len(req.get("messages") or [])), flush=True)
        user = ""
        for m in req.get("messages") or []:
            if m.get("role") == "user":
                user = m.get("content", "")
        resp = {
            "model": MODEL,
            "created_at": "2026-12-30T00:00:00Z",
            "message": {"role": "assistant", "content": "NULLCLAW_OLLAMA_LINK_OK: " + str(user)[:80]},
            "done": True,
            "done_reason": "stop",
            "total_duration": 1000,
            "load_duration": 0,
            "prompt_eval_count": 5,
            "eval_count": 8,
        }
        body = json.dumps(resp).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 11434), Handler).serve_forever()
