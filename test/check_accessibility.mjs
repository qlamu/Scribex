// Optional local browser check. See "Accessible forms and PDF/UA-1" in README.md.
import assert from "node:assert/strict";
import { chromium } from "../website/wasm/node_modules/playwright-core/index.mjs";

const viewerFiles = "website/wasm/node_modules/pdfjs-dist";
const reader = "tmp/ua/node_modules/@guidepup/virtual-screen-reader/lib/esm/index.browser.js";
const browser = await chromium.launch({ channel: "chrome", args: ["--force-renderer-accessibility"] });
try {
  const page = await browser.newPage({ viewport: { width: 920, height: 920 } });
  // Supply every resource locally. Never follow the example's external link.
  await page.route("**/*", route => {
    const { pathname } = new URL(route.request().url());
    if (pathname === "/") {
      return route.fulfill({
        contentType: "text/html",
        body: `<!doctype html><link rel="stylesheet" href="/web/pdf_viewer.css">
          <div style="position:absolute;inset:0;overflow:auto"><div class="pdfViewer"></div></div>`,
      });
    }
    if (pathname === "/reader.js") return route.fulfill({ path: reader });
    if (pathname === "/pass.pdf") return route.fulfill({ path: "tmp/ua/pass.pdf" });
    if (/^\/(build|web)\//.test(pathname)) return route.fulfill({ path: viewerFiles + pathname });
    return route.abort();
  });
  await page.goto("http://localhost/");
  await page.evaluate(async () => {
    const lib = await import("/build/pdf.mjs");
    lib.GlobalWorkerOptions.workerSrc = "/build/pdf.worker.mjs";
    const { EventBus, PDFViewer } = await import("/web/pdf_viewer.mjs");
    const viewer = new PDFViewer({
      container: document.body.firstElementChild,
      eventBus: new EventBus(),
      imageResourcesPath: "/web/images/",
    });
    viewer.setDocument(await lib.getDocument({ url: "http://localhost/pass.pdf" }).promise);
    await viewer.pagesPromise;
  });
  await page.getByRole("link", { name: "library hours" }).waitFor();
  const spoken = await page.evaluate(async () => {
    const { virtual } = await import("/reader.js");
    await virtual.start({ container: document.body });
    for (let i = 0; i < 100 && await virtual.lastSpokenPhrase() !== "end of document"; i++) {
      await virtual.next();
    }
    const log = await virtual.spokenPhraseLog();
    await virtual.stop();
    return log.join("\n");
  });
  let offset = 0;
  for (const phrase of [
    "River Street Library", "heading, Reading room pass, level 1",
    "textbox, Full name", "textbox, Email address", "Send me a renewal reminder",
    "checkbox, not checked", "heading, Your visit, level 2", "Lockers are available",
    "link, library hours", "end of document",
  ]) {
    const index = spoken.indexOf(phrase, offset);
    assert(index >= 0, `Missing or out of order: ${phrase}\n${spoken}`);
    offset = index + phrase.length;
  }

  await page.locator(".textLayer").focus();
  const controls = ["Full name", "Email address", "Send me a renewal reminder",
    "Lockers are available at the front desk.", "library hours"];
  for (const name of controls) {
    await page.keyboard.press("Tab");
    // PDF.js puts the checkbox label on the region containing the input.
    assert.equal(await page.evaluate(() =>
      document.activeElement.closest("[aria-label]")?.getAttribute("aria-label")), name);
    if (name === "Full name") await page.keyboard.type("Rina");
    if (name === "Send me a renewal reminder") await page.keyboard.press("Space");
  }
  assert(await page.getByRole("checkbox").isChecked());
  assert.equal(await page.getByRole("textbox", { name: "Full name" }).inputValue(), "Rina");
  console.log("Verified simulated reading order, labels, tab order and keyboard edits");
} finally {
  await browser.close();
}
