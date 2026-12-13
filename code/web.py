import json
import socket
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import Request, urlopen


class Web(BaseHTTPRequestHandler):
    def reply(self, code, body):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply(200, f"Hello from {socket.gethostname()}\n".encode())

    def do_POST(self):
        if self.path != "/tasks":
            return self.reply(404, b"")
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 1024:
                return self.reply(400, b"invalid size")
            body = self.rfile.read(size)
            meta = Request("http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/token",
                           headers={"Metadata-Flavor": "Google"})
            with urlopen(meta, timeout=3) as response:
                token = json.load(response)["access_token"]
            request = Request("https://functions.yandexcloud.net/" + sys.argv[1], body,
                              {"Authorization": "Bearer " + token, "Content-Type": "application/json"})
            with urlopen(request, timeout=24) as response:
                self.reply(response.status, response.read())
        except Exception as error:
            print(type(error).__name__, flush=True)
            self.reply(502, b"function call failed")


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Web).serve_forever()
