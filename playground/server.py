"""Loopback-only Scribex playground. Start from a checkout with python3 playground/server.py."""

import base64
import json
import os
import shutil
import subprocess
import tempfile
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
TIMEOUT = 5
ASSETS = {
    "/": ("text/html", HERE / "index.html"),
    "/engine.js": ("text/javascript", HERE / "engine.js"),
    "/app.js": ("text/javascript", HERE / "app.js"),
    "/style.css": ("text/css", HERE / "style.css"),
    "/mark.svg": ("image/svg+xml", ROOT / "website/public/mark.svg"),
}
WORKER = [
    "elixir", "--erl", "+S 1:1", "-pa", str(ROOT / "_build/dev/lib/scribex/ebin"),
    str(HERE / "render.exs"),
]


def encode(data):
    return base64.b64encode(data).decode("ascii")


def render(source, debug=False):
    # A disposable working directory and VM per request. Never pass the
    # source as command-line arguments, filenames or executable code.
    with tempfile.TemporaryDirectory() as work:
        env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL") if k in os.environ}
        env.update(HOME=work, ERL_CRASH_DUMP_SECONDS="0")
        result = subprocess.run(
            WORKER + (["--debug"] if debug else []),
            cwd=work, env=env, input=source, timeout=TIMEOUT,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        pdf = result.stdout
        if result.returncode or not pdf.startswith(b"%PDF-"):
            if pdf.startswith(b"Error: "):
                raise ValueError(pdf[7:].decode("utf-8", "replace"))
            raise ValueError("Renderer stopped. Check the input or try a smaller example.")

        # Ask for one extra page to detect overflow without rasterizing the rest.
        subprocess.run(
            ["pdftoppm", "-png", "-scale-to", "1100", "-l", "5", "-", "page"],
            cwd=work, input=pdf, timeout=TIMEOUT, check=True, stderr=subprocess.DEVNULL,
        )
        pages = sorted(Path(work).glob("page-*.png"))
        if len(pages) > 4:
            raise ValueError("Keep the document to four pages, including automatic breaks.")
        if not pages:
            raise ValueError("No preview available.")
        return {"pdf": encode(pdf), "pages": [encode(p.read_bytes()) for p in pages]}


class Handler(BaseHTTPRequestHandler):
    timeout = 3

    def reply(self, status, body, mime="text/plain"):
        self.send_response(status)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy",
                         "default-src 'self'; img-src 'self' data:; frame-ancestors 'none'; "
                         "object-src 'none'; base-uri 'none'; form-action 'none'")
        self.end_headers()
        self.wfile.write(body)

    @property
    def host(self):
        return f"127.0.0.1:{self.server.server_port}"

    def do_GET(self):
        if self.headers.get("Host") != self.host:
            return self.reply(403, b"Use the local playground address.")
        if self.path == "/examples":
            samples = {p.stem: p.read_text(encoding="utf-8") for p in (HERE / "examples").glob("*.exs")}
            return self.reply(200, json.dumps(samples).encode(), "application/json")
        if self.path not in ASSETS:
            return self.reply(404, b"Unknown path.")
        mime, path = ASSETS[self.path]
        self.reply(200, path.read_bytes(), mime)

    def do_POST(self):
        if self.path != "/render":
            return self.reply(404, b"Unknown path.")
        if self.headers.get("Host") != self.host or self.headers.get("Origin") != "http://" + self.host:
            return self.reply(403, b"Use the local playground address.")
        if self.headers.get_content_type() != "text/plain" or "Transfer-Encoding" in self.headers:
            return self.reply(415, b"Send plain text with a Content-Length.")
        length = self.headers.get("Content-Length", "")
        if not length.isascii() or not length.isdigit() or len(length) > 4 or int(length) > 8192:
            return self.reply(413, b"Enter up to 8192 bytes of UTF-8.")
        source = self.rfile.read(int(length))
        if not source or len(source) != int(length):
            return self.reply(400, b"Enter a Scribex pipeline.")
        try:
            source.decode("utf-8")
        except UnicodeDecodeError:
            return self.reply(422, b"Enter UTF-8 text.")
        debug = self.headers.get("X-Scribex-Debug", "false")
        if debug not in ("true", "false"):
            return self.reply(400, b"Expected a boolean debug flag.")
        try:
            result = render(source, debug == "true")
        except ValueError as error:
            return self.reply(422, str(error).encode())
        except subprocess.TimeoutExpired:
            return self.reply(408, b"Time limit reached. Try a smaller example.")
        except (OSError, subprocess.CalledProcessError):
            return self.reply(500, b"Check the local Elixir and Poppler installations.")
        self.reply(200, json.dumps(result).encode(), "application/json")


if __name__ == "__main__":
    if not shutil.which("pdftoppm"):
        raise SystemExit("Install Poppler for pdftoppm previews.")
    subprocess.run(["mix", "compile"], cwd=ROOT, env=dict(os.environ, MIX_ENV="dev"), check=True)
    # Serve serially so tabs cannot start unbounded parallel workers.
    with HTTPServer(("127.0.0.1", 8735), Handler) as server:
        print("Open http://127.0.0.1:8735/   (Ctrl+C to stop)", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
