# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

"""GitHub for Tests/InstallScriptTests.sh, on 127.0.0.1.

Serves the folder given as the first argument. /api/... is the REST API,
/gh/... the website, with two switches the test flips by writing files in
that folder: `api-refused` makes the API answer 403 as when it's rate
limited, and `latest` holds the tag /releases/latest redirects to. Each
request goes on a line of `requests.log`.
"""

import http.server
import os
import sys
import urllib.parse

ROOT = os.path.abspath(sys.argv[1])
PORT = int(sys.argv[2])
LATEST = "/gh/wrr-studio/OpenBar/releases/latest"


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, body=b"", headers=()):
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = urllib.parse.urlsplit(self.path).path
        with open(os.path.join(ROOT, "requests.log"), "a") as log:
            log.write(path + "\n")
        if path.startswith("/api/") and os.path.exists(os.path.join(ROOT, "api-refused")):
            self.send(403, b'{"message": "API rate limit exceeded"}')
            return
        if path == LATEST:
            try:
                with open(os.path.join(ROOT, "latest")) as f:
                    tag = f.read().strip()
            except FileNotFoundError:
                self.send(404)
                return
            self.send(302, headers=[("Location", f"/gh/wrr-studio/OpenBar/releases/tag/{tag}")])
            return
        file = os.path.normpath(os.path.join(ROOT, path.lstrip("/")))
        if not file.startswith(ROOT + os.sep) or not os.path.isfile(file):
            self.send(404)
            return
        with open(file, "rb") as f:
            self.send(200, f.read())


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
