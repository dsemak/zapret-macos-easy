#!/usr/bin/env python3
"""Serve zapret.pac over HTTP — Chrome ignores file:// PAC URLs."""
from __future__ import annotations

import argparse
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--pac", required=True)
    p.add_argument("--bind", default="127.0.0.1")
    p.add_argument("--port", type=int, default=9877)
    args = p.parse_args()
    pac_path = Path(args.pac)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *a) -> None:
            return

        def do_GET(self) -> None:  # noqa: N802
            if self.path not in ("/", "/zapret.pac", "/proxy.pac"):
                self.send_error(404)
                return
            try:
                body = pac_path.read_bytes()
            except OSError:
                self.send_error(500, "pac missing")
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/x-ns-proxy-autoconfig")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(body)

    httpd = ThreadingHTTPServer((args.bind, args.port), Handler)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
