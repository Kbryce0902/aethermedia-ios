#!/usr/bin/env python3
"""Serve the simulator tests' video fixtures with single-byte ranges on loopback only."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re

FIXTURES = Path(__file__).resolve().parents[1] / "Tests" / "AetherMediaTests" / "Fixtures"
MEDIA = {"audio-only.mp4", "controls.mp4", "controls.mkv", "finish.mp4", "mkv-aac.mkv"}


class MediaHandler(BaseHTTPRequestHandler):
    def do_HEAD(self):
        self.serve_media(False)

    def do_GET(self):
        self.serve_media(True)

    def serve_media(self, include_body):
        name = self.path.removeprefix("/")
        if name == "blocked.mkv":
            self.send_error(403)
            return
        if name not in MEDIA:
            self.send_error(404)
            return
        body = (FIXTURES / name).read_bytes()
        total = len(body)
        start, end = 0, total - 1
        byte_range = self.headers.get("Range")
        if byte_range:
            m = re.fullmatch(r"bytes=(\d*)-(\d*)", byte_range)
            if not m or (not m[1] and not m[2]):
                self.send_error(416)
                return
            if m[1]:
                start = int(m[1])
                if m[2]:
                    end = min(end, int(m[2]))
            else:
                start = max(0, total - int(m[2]))
            if start > end:
                self.send_error(416)
                return
        self.send_response(206 if byte_range else 200)
        self.send_header("Content-Type", "video/mp4" if name.endswith(".mp4") else "video/x-matroska")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if byte_range:
            self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
        self.end_headers()
        if include_body:
            try:
                self.wfile.write(body[start:end + 1])
            except (BrokenPipeError, ConnectionResetError):
                pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 18764), MediaHandler) as server:
        server.serve_forever()
