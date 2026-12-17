// Run from the repository root against an ordinary static server.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdir, readFile } from "node:fs/promises";
import { chromium } from "playwright-core";

const site = process.argv[2] || "http://127.0.0.1:8734/";
const out = "tmp/browser";
await mkdir(out, { recursive: true });

function pixels(pdf) {
  // Native zlib and the Wasm build may compress the same page differently.
  return execFileSync("pdftoppm", ["-scale-to", "600", "-"], { input: pdf, maxBuffer: 8 << 20 });
}

const browser = await chromium.launch({ channel: "chrome" });
try {
  for (const width of [1280, 390]) {
    const page = await browser.newPage({ viewport: { width, height: 850 }, reducedMotion: "reduce" });
    const errors = [];
    const requests = [];
    page.on("pageerror", error => errors.push(error.message));
    page.on("request", req => requests.push(req));
    const fits = () => page.evaluate(() => document.documentElement.scrollWidth <= innerWidth);
    const ready = async () => {
      await page.locator("#preview:visible, #status.error").waitFor();
      assert.equal(await page.locator("#status.error").count(), 0, await page.innerText("#status"));
      await page.locator("#preview").evaluate(img => img.decode());
      assert(await fits());
    };

    await page.goto(site);
    const start = width === 390 ? "book" : "poster";
    const card = page.locator('a[href="playground/?example=' + start + '"]');
    await card.scrollIntoViewIfNeeded();
    await page.locator(".try img").evaluateAll(images => Promise.all(images.map(img => img.decode())));
    assert(await fits());
    assert(!requests.some(req => req.url().includes("/runtime/")));
    await page.locator(".try").screenshot({ path: out + "/gallery-" + width + ".png" });
    await card.click();
    await ready();
    assert(await page.evaluate(() => crossOriginIsolated));
    assert.equal(await page.inputValue("#example"), start);
    await page.screenshot({ path: out + "/editor-" + width + ".png", fullPage: true });

    for (const name of [start, "invoice", start === "book" ? "poster" : "book"]) {
      if (name !== start) {
        await page.selectOption("#example", name);
        await ready();
      }
      const path = "tmp/site/playground/examples/" + name;
      assert.equal(await page.inputValue("#source"), await readFile(path + ".exs", "utf8"));
      const downloaded = page.waitForEvent("download");
      await page.click("#download");
      const file = out + "/" + name + "-" + width + ".pdf";
      await (await downloaded).saveAs(file);
      const pdf = await readFile(file);
      const native = await readFile(path + ".pdf");
      assert(pixels(pdf).equals(pixels(native)), name + " differs from native rendering");
      console.log(width, name, pdf.length, "bytes, identical bytes:", pdf.equals(native));
      if (name === "book") {
        await page.click("#next");
        assert.equal(await page.innerText("#count"), "2 / 2");
      }
      const original = await page.getAttribute("#download", "href");
      const preview = await page.getAttribute("#preview", "src");
      await page.check("#debug");
      await ready();
      assert(await page.isVisible("#guides"));
      assert.notEqual(await page.getAttribute("#preview", "src"), preview);
      assert.equal(await page.inputValue("#source"), await readFile(path + ".exs", "utf8"));
      const guided = await page.getAttribute("#download", "href");
      assert(!pixels(Buffer.from(guided.split(",")[1], "base64")).equals(pixels(pdf)));
      if (name === "invoice") {
        await page.screenshot({ path: out + "/debug-" + width + ".png", fullPage: true });
      }
      await page.uncheck("#debug");
      await ready();
      assert.equal(await page.getAttribute("#download", "href"), original);
      assert.equal(await page.getAttribute("#preview", "src"), preview);
      if (name === "book") {
        assert.equal(await page.innerText("#count"), "2 / 2");
        await page.click("#prev");
      }
    }

    const source = page.locator("#source");
    for (const [invalid, message] of [
      ['Scribex.new() |> File.read!("x")', /unsupported/],
      ["é".repeat(4097), /8192/],
      ["Scribex.new()" + " |> Scribex.add_page()".repeat(4) + " |> Scribex.render()", /four pages/]
    ]) {
      await source.fill(invalid);
      await page.click("#run");
      await page.locator("#status.error").waitFor();
      assert.match(await page.innerText("#status"), message);
      assert(await page.locator("#download").isHidden());
    }
    await source.fill('Scribex.new() |> Scribex.paragraph("Édition") |> Scribex.render()');
    await source.press("Control+Enter");
    await ready();
    await page.click("#reset");
    await ready();
    assert(requests.some(req => req.url().endsWith("/beam.wasm")));
    assert(requests.every(req => req.method() === "GET" && req.url().startsWith(site)));
    assert.deepEqual(errors, []);
    await page.close();
  }
} finally {
  await browser.close();
}
