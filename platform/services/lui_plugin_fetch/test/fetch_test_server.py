#!/usr/bin/env python3
"""Minimal loopback HTTP server for the lui_plugin_fetch test.

Endpoints:
  /echo            echoes method, path, headers and body back as JSON
  /get             fixed plain-text body
  /redirect        302 -> /get
  /redirect_chain  302 -> /redirect
  /status/<n>      empty body with status <n>
"""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    post_headers = threading.Barrier(3, timeout=5)
    release_posts = threading.Event()

    def _wait_for_post_headers(self):
        try:
            self.post_headers.wait()
            return True
        except threading.BrokenBarrierError:
            self.send_error(408, "Concurrent POST headers did not arrive")
            return False

    def handle_expect_100(self):
        if self.path == "/concurrent-post":
            if not self._wait_for_post_headers():
                return False
            if not self.release_posts.wait(timeout=5):
                self.send_error(408, "Concurrent POSTs were not released")
                return False
            # libcurl can send without 100 Continue after its Expect timeout.
            # Check both the buffered reader and the socket for early bytes.
            timeout = self.connection.gettimeout()
            self.connection.setblocking(False)
            try:
                early_body = self.rfile.peek(1)
            finally:
                self.connection.settimeout(timeout)
            if early_body:
                self.send_error(417, "POST body arrived before 100 Continue")
                return False
        return super().handle_expect_100()

    def _echo(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else b""
        payload = json.dumps(
            {
                "method": self.command,
                "path": self.path,
                "headers": [[k, v] for k, v in self.headers.items()],
                "body": body.decode("latin-1"),
            }
        ).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("X-Test-Server", "lui-fetch-test")
        self.end_headers()
        self.wfile.write(payload)

    def _fixed(self, body):
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Test-Server", "lui-fetch-test")
        self.end_headers()
        self.wfile.write(body)

    def _route(self):
        if self.path == "/concurrent-post-ready":
            if self._wait_for_post_headers():
                self._fixed(b"")
        elif self.path == "/concurrent-post-release":
            self.release_posts.set()
            self._fixed(b"")
        elif self.path == "/concurrent-post":
            self._fixed(self.rfile.read(int(self.headers["Content-Length"])))
        elif self.path in ("/slow_redirect", "/slow_redirect_hop"):
            time.sleep(0.65)
            self.send_response(302)
            self.send_header("Location", "/slow_redirect_hop" if self.path == "/slow_redirect" else "/get")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/slow_body":
            self.send_response(200)
            self.send_header("Content-Length", "4")
            self.end_headers()
            try:
                for byte in b"body":
                    self.wfile.write(bytes([byte]))
                    self.wfile.flush()
                    time.sleep(0.35)
            except (BrokenPipeError, ConnectionResetError):
                pass
        elif self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/get")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/redirect_chain":
            self.send_response(302)
            self.send_header("Location", "/redirect")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/get":
            self._fixed(b"lui fetch test body\n")
        elif self.path.startswith("/status/"):
            code = int(self.path.rsplit("/", 1)[1])
            self.send_response(code)
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            self._echo()

    do_GET = _route
    do_POST = _route
    do_PUT = _route
    do_DELETE = _route

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler) as server:
        def stop_at_eof():
            sys.stdin.buffer.read()
            server.shutdown()

        threading.Thread(target=stop_at_eof, daemon=True).start()
        server.serve_forever(poll_interval=0.05)
