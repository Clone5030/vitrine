#!/usr/bin/env python3
"""A SponsorBlock server on 127.0.0.1 for testing submitting and voting. Nothing leaves this Mac.

POSTs are checked the way SponsorBlockServer checks them and answered in its words. A videoID or UUID of
"refuse-<status>" is answered with that status, one of "redirect:<base>" is redirected there, one starting
"slow-" is answered after 3 s, and one starting "drop-" gets the connection closed with no answer. GET /_last
returns the last POST and how many there have been. With --episode <id>, GET /api/skipSegments/<prefix> offers
that episode two skip segments, a mute one (which drops a vote, as above) and one over the whole episode, filtered by
actionTypes as the server does ("skip" when not asked), for a simulator. One voted wrong is offered no more.

Usage: mock.py [port, 0 for any free one] [--episode <id>]; prints the port it listens on.
"""
import hashlib
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

REFUSALS = {
    403: "Submission rejected due to a tip from a moderator: mock reason",
    409: "Segment has already been submitted before.",
    429: "Submission already in progress",
    502: "<html><body>Bad gateway</body></html>",
}
EPISODE = sys.argv[sys.argv.index("--episode") + 1] if "--episode" in sys.argv else None
last = {}
voted_out = set()
posts = 0


class Handler(BaseHTTPRequestHandler):
    def answer(self, status, body=""):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/_last":
            return self.answer(200, json.dumps(last))
        if EPISODE and self.path.startswith("/api/skipSegments/"):
            prefix = urlsplit(self.path).path.rsplit("/", 1)[1]
            if hashlib.sha256(EPISODE.encode()).hexdigest().startswith(prefix):
                asked = json.loads(parse_qs(urlsplit(self.path).query).get("actionTypes", ['["skip"]'])[0])
                segments = [{"segment": [s, e], "category": c, "actionType": a, "UUID": f"{'drop' if a == 'mute' else 'mock'}-{c}-{a}"}
                            for s, e, c, a in ((60, 90, "sponsor", "skip"), (200, 230, "selfpromo", "skip"),
                                               (300, 330, "intro", "mute"), (0, 0, "sponsor", "full"))
                            if a in asked and f"mock-{c}-{a}" not in voted_out]
                return self.answer(200, json.dumps([{"videoID": EPISODE, "segments": segments}]))
        self.answer(404, "Not Found")

    def do_POST(self):
        url = urlsplit(self.path)
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        body = json.loads(raw) if raw else None
        global posts
        posts += 1
        last.clear()
        last.update(path=url.path, query=query, body=body, agent=self.headers.get("User-Agent"), count=posts)
        print("POST", url.path, file=sys.stderr)  # never the query or body: they carry the private id

        if url.path == "/api/skipSegments":
            target, user = body.get("videoID", ""), body.get("userID", "")
            if not target or not isinstance(body.get("segments"), list) or not body["segments"]:
                return self.answer(400, "Bad Request: missing videoID or segments")
        elif url.path == "/api/voteOnSponsorTime":
            target, user = query.get("UUID", ""), query.get("userID", "")
            if not target or ("type" in query) == ("category" in query):
                return self.answer(400, "Bad Request: UUID and one of type or category")
        else:
            return self.answer(404, "Not Found")
        if target.startswith("redirect:"):
            self.send_response(307)  # keeps the method and body, so a client that follows leaks both
            self.send_header("Location", target[9:] + self.path)
            self.send_header("Content-Length", "0")
            return self.end_headers()
        if target.startswith("drop-"):
            self.close_connection = True
            return
        if target.startswith("slow-"):
            time.sleep(3)
        if len(user) < 30:
            return self.answer(400, "No valid userID. userID must be at least 30 characters long")
        if target.startswith("refuse-"):
            status = int(target[7:])
            return self.answer(status, REFUSALS[status])
        if query.get("type") == "0":
            voted_out.add(target)
        self.answer(200, "[]" if url.path == "/api/skipSegments" else "")

    def log_message(self, *args):
        pass


port = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 0
server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
print(server.server_port, flush=True)
server.serve_forever()
