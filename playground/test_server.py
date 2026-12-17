"""Integration checks for the local editor, disposable worker and Poppler preview."""

import base64
import io
import json
import threading
import unittest
from http.client import HTTPConnection
from unittest.mock import patch

from pypdf import PdfReader

import server


class PlaygroundTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        httpd = server.HTTPServer(("127.0.0.1", 0), server.Handler)
        cls.host = f"127.0.0.1:{httpd.server_port}"
        thread = threading.Thread(target=httpd.serve_forever)
        thread.start()
        cls.addClassCleanup(httpd.server_close)
        cls.addClassCleanup(thread.join)
        cls.addClassCleanup(httpd.shutdown)

    def request(self, body=None, path="/render", status=200, **headers):
        conn = HTTPConnection(self.host, timeout=15)
        try:
            headers = {"Origin": "http://" + self.host, "Content-Type": "text/plain", **headers}
            conn.request("GET" if body is None else "POST", path, body, headers)
            response = conn.getresponse()
            data = response.read()
            self.assertEqual(response.status, status, data[:300])
            return data
        finally:
            conn.close()

    def test_examples(self):
        samples = json.loads(self.request(path="/examples"))
        self.assertEqual(set(samples), {"poster", "invoice", "book"})
        for name, text in [("poster", "Solstice"), ("invoice", "€860"), ("book", "tomorrow")]:
            result = json.loads(self.request(samples[name].encode()))
            pdf = PdfReader(io.BytesIO(base64.b64decode(result["pdf"])), strict=True)
            self.assertEqual(len(pdf.pages), 2 if name == "book" else 1)
            self.assertIn(text, pdf.pages[-1].extract_text())
            self.assertEqual(len(pdf.pages), len(result["pages"]))
            for page in result["pages"]:
                self.assertTrue(base64.b64decode(page).startswith(b"\x89PNG"))

    def test_debug_layout(self):
        sample = b'Scribex.new() |> Scribex.paragraph("Draft") |> Scribex.render()'
        plain = json.loads(self.request(sample))
        debug = json.loads(self.request(sample, **{"X-Scribex-Debug": "true"}))
        self.assertNotEqual(debug["pages"], plain["pages"])
        self.assertEqual(debug, json.loads(self.request(sample.replace(b"new()", b"new(debug: true)"))))
        self.assertEqual(plain, json.loads(self.request(sample, **{"X-Scribex-Debug": "false"})))
        self.request(sample, status=400, **{"X-Scribex-Debug": "invalid"})
        invalid = sample.replace(b"new()", b"new(debug: 1)")
        self.assertIn(b"boolean", self.request(invalid, status=422, **{"X-Scribex-Debug": "true"}))

    def test_http_boundary(self):
        self.request(path="/../mix.exs", status=404)
        self.request(b"x", Origin="https://example.org", status=403)
        self.request(b"x", Host="example.org", status=403)
        self.request(b"x", status=415, **{"Content-Type": "application/json"})
        self.request(b"x" * 8193, status=413)
        self.request(b"", status=400)

    def test_only_literal_pipelines(self):
        for source, message in [
            (b"\xff", b"UTF-8"),
            (b"Scribex.new(", b"Line 1"),
            (b"Scribex.new()", b"render"),
            (b'Scribex.new() |> Scribex.write!("x")', b"unsupported"),
            (b'Scribex.new() |> Scribex.paragraph(File.read!("x")) |> Scribex.render()', b"unsupported"),
            (b'Scribex.new() |> Scribex.paragraph("#{1}") |> Scribex.render()', b"literal"),
            (b"Scribex.new() |> Scribex.space(1 + 1) |> Scribex.render()", b"literal"),
            (b"Scribex.new() |> Scribex.space(2001) |> Scribex.render()", b"2000"),
            (b"Scribex.new() |> Scribex.space([[[[[[[1]]]]]]]) |> Scribex.render()", b"nested"),
            (b"Scribex.new()\n|> Scribex.paragraph(\"Hi\", size: 0) |> Scribex.render()", b"Line 2"),
        ]:
            with self.subTest(source=source):
                self.assertIn(message, self.request(source, status=422))

    def test_limits_and_recovery(self):
        start, end = b"Scribex.new()", b" |> Scribex.render()"
        steps = start + b" |> Scribex.space(0)" * 65 + end
        self.assertIn(b"64 steps", self.request(steps, status=422))
        breaks = start + b' |> Scribex.paragraph("a\\fb\\fc\\fd\\fe")' + end
        self.assertIn(b"four pages", self.request(breaks, status=422))
        # A small input can expand into thousands of pages. Either the heap
        # or the PDF byte limit can trip first depending on garbage collection.
        oversized = start + b' |> Scribex.paragraph("' + b'\\f' * 3800 + b'")' + end
        self.assertRegex(self.request(oversized, status=422), b"512 KiB|Renderer stopped")
        with patch.object(server, "TIMEOUT", 0.05):
            self.request(start + end, status=408)
        result = json.loads(self.request(start + b" |> Scribex.add_page()" * 3 + end))
        self.assertEqual(len(result["pages"]), 4)


if __name__ == "__main__":
    unittest.main()
