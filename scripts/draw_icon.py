"""Draws the app icon in every size, for the phone and the Mac.

Run it, then open the address it prints in a browser. It stops when all pictures are saved.
"""

from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from threading import Thread

ROOT = Path(__file__).parent.parent
PAGE = Path(__file__).with_name("icon.html")
PHONE = ROOT / "android/app/src/main/res/drawable-xxxhdpi/ic_pencil.png"
MAC = ROOT / "mac/App/Assets.xcassets/AppIcon.appiconset"

# Only these can be written, whatever the page asks for.
PLACES = {"/android": PHONE} | {
    f"/mac-{side}": MAC / f"icon-{side}.png" for side in (16, 32, 64, 128, 256, 512, 1024)
}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        self.answer(
            200 if self.path == "/" else 404, PAGE.read_bytes() if self.path == "/" else b""
        )

    def do_POST(self) -> None:
        picture = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path == "/done":
            self.answer(200)
            Thread(target=self.server.shutdown).start()
        elif (place := PLACES.get(self.path)) and picture.startswith(b"\x89PNG"):
            place.parent.mkdir(parents=True, exist_ok=True)
            place.write_bytes(picture)
            print("saved", place.relative_to(ROOT))
            self.answer(200)
        else:
            self.answer(400)

    def answer(self, status: int, body: bytes = b"") -> None:
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format: str, *args: object) -> None:
        """Says nothing for every request."""


if __name__ == "__main__":
    server = HTTPServer(("127.0.0.1", 8770), Handler)
    print("Open http://127.0.0.1:8770 in a browser", flush=True)
    server.serve_forever()
