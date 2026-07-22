#!/usr/bin/env python3
"""
CORS proxy for CareAgent web clients.

Browser cannot call api.x.ai / api.elevenlabs.io directly (CORS).
Local:  http://127.0.0.1:8787
Render: set PORT env (0.0.0.0)

  /xai/*     → https://api.x.ai/*
  /eleven/*  → https://api.elevenlabs.io/*
"""

from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("PORT", "8787"))
HOST = os.environ.get("HOST", "0.0.0.0")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        sys.stderr.write("[proxy] %s\n" % (fmt % args))

    def _cors(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header(
            "Access-Control-Allow-Headers",
            "Content-Type, Authorization, xi-api-key, Accept",
        )
        self.send_header("Access-Control-Max-Age", "86400")

    def do_OPTIONS(self) -> None:  # noqa: N802
        self.send_response(204)
        self._cors()
        self.end_headers()

    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path in ("/", "/health"):
            body = b'{"ok":true,"service":"careagent-cors-proxy"}'
            self.send_response(200)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_error(404)

    def do_POST(self) -> None:  # noqa: N802
        length = int(self.headers.get("Content-Length", "0") or 0)
        body = self.rfile.read(length) if length else b""
        # Keep query string for ElevenLabs output_format etc.
        path = self.path

        if path.startswith("/xai/"):
            target = "https://api.x.ai/" + path[len("/xai/") :]
            headers = {
                "Content-Type": self.headers.get("Content-Type", "application/json"),
                "Authorization": self.headers.get("Authorization", ""),
            }
        elif path.startswith("/eleven/"):
            target = "https://api.elevenlabs.io/" + path[len("/eleven/") :]
            headers = {
                "Content-Type": self.headers.get("Content-Type", "application/json"),
                "xi-api-key": self.headers.get("xi-api-key", ""),
                "Accept": self.headers.get("Accept", "audio/mpeg"),
            }
        else:
            self.send_error(404, "Use /xai/... or /eleven/...")
            return

        headers = {k: v for k, v in headers.items() if v}

        req = urllib.request.Request(target, data=body, headers=headers, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = resp.read()
                self.send_response(resp.status)
                self._cors()
                ct = resp.headers.get("Content-Type", "application/octet-stream")
                self.send_header("Content-Type", ct)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        except urllib.error.HTTPError as e:
            err = e.read()
            self.send_response(e.code)
            self._cors()
            self.send_header("Content-Type", e.headers.get("Content-Type", "text/plain"))
            self.send_header("Content-Length", str(len(err)))
            self.end_headers()
            self.wfile.write(err)
        except Exception as e:  # noqa: BLE001
            payload = json.dumps({"error": str(e)}).encode("utf-8")
            self.send_response(502)
            self._cors()
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)


def main() -> None:
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    print(f"CareAgent CORS proxy: http://{HOST}:{PORT}", flush=True)
    print("  /xai/v1/chat/completions  → api.x.ai", flush=True)
    print("  /eleven/v1/text-to-speech → elevenlabs", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.", flush=True)


if __name__ == "__main__":
    main()
