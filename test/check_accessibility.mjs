// Optional local browser check. See "Accessible forms and PDF/UA-1" in README.md.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { chromium, firefox, webkit } from "../website/wasm/node_modules/playwright-core/index.mjs";

// Run the same PDF.js and virtual reader in Playwright and native Safari.
async function readPass() {
  const lib = await import("/build/pdf.mjs");
  lib.GlobalWorkerOptions.workerSrc = "/build/pdf.worker.mjs";
  const { EventBus, PDFViewer } = await import("/web/pdf_viewer.mjs");
  const viewer = new PDFViewer({
    container: document.body.firstElementChild,
    eventBus: new EventBus(),
    imageResourcesPath: "/web/images/",
  });
  const doc = await lib.getDocument({ url: "/pass.pdf" }).promise;
  window.reopen = async () => {
    const saved = await lib.getDocument({ data: await doc.saveDocument() }).promise;
    const fields = await saved.getFieldObjects();
    return ["name", "requests", "visit", "room", "reminder"].map(name => fields.get(name).at(-1).value);
  };
  viewer.setDocument(doc);
  await viewer.pagesPromise;
  const deadline = performance.now() + 20000;
  while (!document.querySelector('[aria-label="library hours"]')) {
    if (performance.now() > deadline) throw new Error("Missing library hours link");
    await new Promise(requestAnimationFrame);
  }
  const { virtual } = await import("/reader.js");
  await virtual.start({ container: document.body });
  for (let i = 0; i < 100 && await virtual.lastSpokenPhrase() !== "end of document"; i++) {
    await virtual.next();
  }
  const log = await virtual.spokenPhraseLog();
  await virtual.stop();
  document.querySelector(".textLayer").focus();
  return log.join("\n");
}

// Serve only local assets on a random loopback port. Never follow the example link.
const files = {
  "/pass.pdf": ["tmp/ua/pass.pdf", "application/pdf"],
  "/reader.js": ["tmp/ua/node_modules/@guidepup/virtual-screen-reader/lib/esm/index.browser.js", "text/javascript"],
  "/web/pdf_viewer.css": ["website/wasm/node_modules/pdfjs-dist/web/pdf_viewer.css", "text/css"],
};
const server = createServer(async (req, res) => {
  const { pathname } = new URL(req.url, "http://localhost");
  if (pathname === "/") {
    res.setHeader("Content-Type", "text/html; charset=utf-8");
    return res.end(`<!doctype html><link rel="stylesheet" href="/web/pdf_viewer.css">
      <div style="position:absolute;inset:0;overflow:auto"><div class="pdfViewer"></div></div>
      <script type="module">(${readPass})().then(log => window.spoken = log,
        error => window.spoken = String(error))</script>`);
  }
  let file = files[pathname];
  if (/^\/(build|web)\/[\w.]+\.mjs$/.test(pathname)) {
    file = ["website/wasm/node_modules/pdfjs-dist" + pathname, "text/javascript"];
  } else if (/^\/web\/images\/[\w-]+\.svg$/.test(pathname)) {
    file = ["website/wasm/node_modules/pdfjs-dist" + pathname, "image/svg+xml"];
  }
  try {
    if (!file) return res.writeHead(404).end();
    res.setHeader("Content-Type", file[1]);
    res.end(await readFile(file[0]));
  } catch {
    res.writeHead(404).end();
  }
});

async function check(spoken, evaluate, press, linkKey) {
  let offset = 0;
  for (const phrase of [
    "River Street Library", "heading, Reading room pass, level 1",
    "textbox, Full name", "textbox, Email address", "textbox, Access requests (optional)",
    "Visit time — Morning", "radio, checked", "Visit time — Afternoon", "radio, not checked",
    "region, Reading room", "combobox, Main hall", "Send me a renewal reminder",
    "checkbox, not checked", "heading, Your visit, level 2", "Lockers are available",
    "link, library hours", "end of document",
  ]) {
    const index = spoken.indexOf(phrase, offset);
    assert(index >= 0, `Missing or out of order: ${phrase}\n${spoken}`);
    offset = index + phrase.length;
  }

  // PDF.js can put a control's label on its enclosing region.
  const label = () => evaluate(() => document.activeElement.closest("[aria-label]")?.ariaLabel);
  const tab = async name => {
    await press("Tab");
    assert.equal(await label(), name);
  };
  await tab("Full name");
  await press("R");
  await tab("Email address");
  await tab("Access requests (optional)");
  await press("A");
  await press("Enter");
  await press("B");
  await tab("Visit time — Morning");
  await press("ArrowDown");
  assert.equal(await label(), "Visit time — Afternoon");
  await tab("Reading room");
  await press("q");
  await tab("Send me a renewal reminder");
  await press("Space");
  await tab("Lockers are available at the front desk.");
  // WebKit on macOS uses Option+Tab to reach hyperlinks by default.
  await press(linkKey);
  assert.equal(await label(), "library hours");
  assert.deepEqual(await evaluate(() => [
    document.querySelector('[name="name"]').value,
    document.querySelector("textarea").value,
    ...Array.from(document.querySelectorAll('input[type="radio"]'), radio => radio.checked),
    document.querySelector("select").value,
    document.querySelector('input[type="checkbox"]').checked,
  ]), ["R", "A\nB", false, true, "Quiet room", true]);
  assert.deepEqual(await evaluate(() => window.reopen()), ["R", "A\nB", "PM", "Quiet room", "Yes"]);
}

async function safariCheck(url) {
  const { default: webdriver } = await import("../tmp/ua/node_modules/selenium-webdriver/index.js");
  const { Builder, Key } = webdriver;
  const driver = await new Builder().forBrowser("safari").build();
  try {
    await driver.get(url);
    const evaluate = fn => driver.executeAsyncScript(`
      const done = arguments[arguments.length - 1];
      Promise.resolve((${fn})()).then(done, error => done(String(error)));
    `);
    const spoken = await driver.wait(() => evaluate(() => window.spoken), 30000);
    const keys = { Tab: Key.TAB, ArrowDown: Key.ARROW_DOWN, Space: Key.SPACE, Enter: Key.ENTER };
    await check(spoken, evaluate, key => driver.actions().sendKeys(keys[key] ?? key).perform(), "Tab");
  } finally {
    await driver.quit();
  }
}

async function playwrightCheck(name, url) {
  const engine = { chromium, firefox, webkit }[name];
  assert(engine, `Unknown browser: ${name}`);
  const browser = await engine.launch(name === "chromium"
    ? { channel: "chrome", args: ["--force-renderer-accessibility"] } : {});
  try {
    const page = await browser.newPage({ viewport: { width: 920, height: 1180 } });
    await page.goto(url);
    await page.waitForFunction(() => window.spoken);
    await check(await page.evaluate(() => window.spoken), fn => page.evaluate(fn),
      key => page.keyboard.press(key), name === "webkit" && process.platform === "darwin" ? "Alt+Tab" : "Tab");
  } finally {
    await browser.close();
  }
}

await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
try {
  const url = `http://127.0.0.1:${server.address().port}/`;
  const names = process.argv.slice(2);
  for (const name of names.length ? names : ["chromium"]) {
    if (name === "safari") await safariCheck(url);
    else await playwrightCheck(name, url);
    console.log(`${name}: verified simulated reading order, labels, tab order and saved keyboard edits`);
  }
} finally {
  server.close();
}
