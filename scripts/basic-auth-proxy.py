#!/usr/bin/env python3
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# A tiny reverse proxy for contract tests: requires HTTP Basic auth (or an X-Api-Key header) and
# forwards to a local Spoolman under a /spoolman base path, like nginx or Caddy would.
#
#   basic-auth-proxy.py LISTEN_PORT UPSTREAM_URL USER PASSWORD API_KEY [--no-challenge]
#
# Unauthenticated requests get 401 with an HTML body, the way most proxies answer. Test use only.
# --no-challenge leaves out `WWW-Authenticate`: swift-corelibs-foundation's URLSession on Linux
# hangs on a 401 that carries a Basic challenge (iOS returns the 401 as expected).
import base64, sys, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

port, upstream, user, password, api_key = int(sys.argv[1]), sys.argv[2].rstrip("/"), *sys.argv[3:6]
challenge = "--no-challenge" not in sys.argv[6:]
expected = "Basic " + base64.b64encode(f"{user}:{password}".encode()).decode()
PREFIX = "/spoolman"

class Proxy(BaseHTTPRequestHandler):
    def log_message(self, *args):  # never log headers
        pass

    def handle_any(self):
        authorized = self.headers.get("Authorization") == expected or self.headers.get("X-Api-Key") == api_key
        if not authorized:
            body = b"<html><body><h1>401 Authorization Required</h1></body></html>"
            self.send_response(401)
            if challenge:
                self.send_header("WWW-Authenticate", 'Basic realm="spoolman"')
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if not self.path.startswith(PREFIX + "/"):
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        length = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(length) if length else None
        headers = {k: v for k, v in self.headers.items()
                   if k.lower() in ("accept", "content-type", "user-agent")}
        req = urllib.request.Request(upstream + self.path[len(PREFIX):], data=data,
                                     method=self.command, headers=headers)
        try:
            with urllib.request.urlopen(req) as r:
                status, body, rh = r.status, r.read(), r.headers
        except urllib.error.HTTPError as e:
            status, body, rh = e.code, e.read(), e.headers
        self.send_response(status)
        for k, v in rh.items():
            if k.lower() in ("content-type", "x-total-count"):
                self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any

ThreadingHTTPServer(("127.0.0.1", port), Proxy).serve_forever()
