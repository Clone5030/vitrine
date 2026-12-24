"""Serves <port>/<path> as `path` and a newline over and over, SIZE bytes at RATE a second, resumable, and appends
"<path> <first byte> <bytes sent>" to the log given as each answer ends. Prints its port."""
import http.server, socketserver, sys, time

SIZES = {"one/small": 2000, "one/weights/big": 24000000, "two/big": 6000000}
RATE = 4000000

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *args): pass
    def do_GET(self):
        path = self.path.lstrip("/")
        size = SIZES.get(path)
        if size is None:
            self.send_error(404)
            return
        asked = self.headers.get("Range")
        start = int(asked.split("=")[1].split("-")[0]) if asked else 0
        self.send_response(206 if asked else 200)
        self.send_header("ETag", '"1"')
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(size - start))
        if asked: self.send_header("Content-Range", f"bytes {start}-{size - 1}/{size}")
        self.end_headers()
        name = (path + "\n").encode()
        body = (name * (size // len(name) + 1))[:size]
        at = start
        try:
            while at < size:
                self.wfile.write(body[at:at + RATE // 20])
                at = min(size, at + RATE // 20)
                time.sleep(0.05)
        except OSError:
            pass
        with open(sys.argv[1], "a") as log: log.write(f"{path} {start} {at - start}\n")

class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    def handle_error(self, request, address): pass   # a request that was stopped

server = Server(("127.0.0.1", 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
