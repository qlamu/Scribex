// Optional local browser check. See "Accessible forms and PDF/UA-1" in README.md.
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { release, type } from "node:os";
import { appendFile, copyFile, mkdtemp, readFile } from "node:fs/promises";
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
  const { virtual } = await import("/reader.js");

  async function read(documentProxy) {
    viewer.setDocument(documentProxy);
    await viewer.pagesPromise;
    const deadline = performance.now() + 20000;
    while (!document.querySelector('[aria-label="library hours"]')) {
      if (performance.now() > deadline) throw new Error("Missing library hours link");
      await new Promise(requestAnimationFrame);
    }
    await virtual.start({ container: document.body });
    try {
      for (let i = 0; i < 100 && await virtual.lastSpokenPhrase() !== "end of document"; i++) {
        await virtual.next();
      }
      return (await virtual.spokenPhraseLog()).join("\n");
    } finally {
      await virtual.stop();
    }
  }

  window.reopen = async () => {
    const saved = await lib.getDocument({ data: await doc.saveDocument() }).promise;
    const fields = await saved.getFieldObjects();
    const values = ["name", "email", "requests", "visit", "room", "reminder"]
      .map(name => fields.get(name).at(-1).value);
    return { values, spoken: await read(saved) };
  };
  const log = await read(doc);
  document.querySelector(".textLayer").focus();
  return log;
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

function checkReading(spoken, edited) {
  let offset = 0;
  for (const phrase of [
    "River Street Library", "heading, Reading room pass, level 1",
    edited ? "textbox, Full name, R," : "textbox, Full name",
    edited ? "textbox, Email address, E," : "textbox, Email address",
    "textbox, Access requests (optional)", ...(edited ? ["A B"] : []),
    "Visit time — Morning", edited ? "radio, not checked" : "radio, checked",
    "Visit time — Afternoon", edited ? "radio, checked" : "radio, not checked",
    "region, Reading room", edited ? "combobox, Quiet room" : "combobox, Main hall",
    "Send me a renewal reminder", edited ? "checkbox, checked" : "checkbox, not checked",
    "heading, Your visit, level 2", "Lockers are available",
    "link, library hours", "end of document",
  ]) {
    const index = spoken.indexOf(phrase, offset);
    const stage = edited ? "Reopened" : "Original";
    assert(index >= 0, `${stage} missing or out of order: ${phrase}\n${spoken}`);
    offset = index + phrase.length;
  }
}

async function check(spoken, evaluate, press, result) {
  checkReading(spoken, false);
  // PDF.js can put a control's label on its enclosing region.
  const label = () => evaluate(() => document.activeElement.closest("[aria-label]")?.ariaLabel);
  const tab = async (name, key = "Tab") => {
    await press(key);
    const actual = await label();
    assert.equal(actual, name, `${key} expected ${name}, reached ${actual}`);
  };
  await tab("Full name");
  await press("R");
  await tab("Email address");
  await press("E");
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
  const note = "Lockers are available at the front desk.";
  await tab(note);

  // Safari's Tab preference determines whether links need Option+Tab.
  // Retry only when focus wrapped to the starting text layer.
  result.linkKey = result.browser === "webkit" && process.platform === "darwin" ? "Option+Tab" : "Tab";
  await press(result.linkKey);
  if (result.browser === "safari" && await evaluate(() => document.activeElement.matches(".textLayer"))) {
    await tab(note, "Shift+Tab");
    result.linkKey = "Option+Tab";
    await press(result.linkKey);
  }
  assert.equal(await label(), "library hours");
  for (const name of [
    note, "Send me a renewal reminder", "Reading room",
    "Visit time — Afternoon", "Access requests (optional)", "Email address", "Full name",
  ]) {
    await tab(name, "Shift+Tab");
  }

  const controls = () => evaluate(() => [
    document.querySelector('[name="name"]').value,
    document.querySelector('[name="email"]').value,
    document.querySelector("textarea").value,
    ...Array.from(document.querySelectorAll('input[type="radio"]'), radio => radio.checked),
    document.querySelector("select").value,
    document.querySelector('input[type="checkbox"]').checked,
  ]);
  const expected = ["R", "E", "A\nB", false, true, "Quiet room", true];
  assert.deepEqual(await controls(), expected);
  const saved = await evaluate(() => window.reopen());
  if (typeof saved === "string") throw new Error(saved);
  assert.deepEqual(saved.values, ["R", "E", "A\nB", "PM", "Quiet room", "Yes"]);
  assert.deepEqual(await controls(), expected);
  checkReading(saved.spoken, true);
}

async function safariCheck(url, result) {
  const { default: webdriver } = await import("../tmp/ua/node_modules/selenium-webdriver/index.js");
  const { Builder, Key } = webdriver;
  const driver = await new Builder().forBrowser("safari").build();
  try {
    result.browserVersion = (await driver.getCapabilities()).getBrowserVersion();
    await driver.get(url);
    const evaluate = fn => driver.executeAsyncScript(`
      const done = arguments[arguments.length - 1];
      Promise.resolve((${fn})()).then(done, error => done(String(error)));
    `);
    const spoken = await driver.wait(() => evaluate(() => window.spoken), 30000);
    const keys = { Tab: Key.TAB, ArrowDown: Key.ARROW_DOWN, Space: Key.SPACE, Enter: Key.ENTER };
    const modifiedTab = modifier =>
      driver.actions().keyDown(modifier).sendKeys(Key.TAB).keyUp(modifier).perform();
    const press = key => {
      if (key === "Shift+Tab") return modifiedTab(Key.SHIFT);
      if (key === "Option+Tab") return modifiedTab(Key.ALT);
      return driver.actions().sendKeys(keys[key] ?? key).perform();
    };
    await check(spoken, evaluate, press, result);
  } finally {
    await driver.quit();
  }
}

async function playwrightCheck(name, url, result) {
  const engine = { chromium, firefox, webkit }[name];
  const browser = await engine.launch(name === "chromium"
    ? { channel: "chrome", args: ["--force-renderer-accessibility"] } : {});
  try {
    result.browserVersion = browser.version();
    const page = await browser.newPage({ viewport: { width: 920, height: 1180 } });
    await page.goto(url);
    await page.waitForFunction(() => window.spoken);
    await check(await page.evaluate(() => window.spoken), fn => page.evaluate(fn),
      key => page.keyboard.press(key === "Option+Tab" ? "Alt+Tab" : key), result);
  } finally {
    await browser.close();
  }
}

const names = process.argv.slice(2);
const both = names[0] === "--both";
if (both) names.shift();
if (!names.length) names.push("chromium");
for (const name of names) {
  assert(["chromium", "firefox", "webkit", "safari"].includes(name), `Unknown browser: ${name}`);
}

// Only validate examples generated by this run. Keep the browser checks
// useful on machines without a local veraPDF installation.
function validatePass(path) {
  const run = spawnSync("verapdf", ["--format", "text", "-f", "ua1", path], { encoding: "utf8" });
  if (run.error?.code === "ENOENT") return { status: "skipped", reason: "veraPDF unavailable" };
  if (run.error) throw run.error;
  if (run.status === 0 && /^PASS .* ua1$/m.test(run.stdout)) return { status: "passed" };
  process.exitCode = 1;
  return { status: "failed", error: run.stdout + run.stderr };
}

const directory = both ? await mkdtemp("tmp/ua/run-") : "tmp/ua";
const passes = both ? ["buffered", "stream"] : ["pass"];
const validation = {};
if (both) {
  console.log(`Passes and local results in ${directory}`);
  for (const pass of passes) {
    const path = `${directory}/${pass}.pdf`;
    const args = ["run", "examples/accessible.exs", path];
    if (pass === "stream") args.push("--stream");
    execFileSync("mix", args, { stdio: "inherit" });
    validation[pass] = validatePass(path);
  }
  await copyFile("test/native_reader.md", `${directory}/native_reader.md`);
}

const version = async path => JSON.parse(await readFile(path + "/package.json", "utf8")).version;
const os = process.platform === "darwin"
  ? "macOS " + execFileSync("sw_vers", ["-productVersion"], { encoding: "utf8" }).trim()
  : type() + " " + release();
const environment = {
  date: new Date().toISOString(),
  os,
  pdfjs: await version("website/wasm/node_modules/pdfjs-dist"),
  virtualReader: await version("tmp/ua/node_modules/@guidepup/virtual-screen-reader"),
};
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
try {
  const url = `http://127.0.0.1:${server.address().port}/`;
  for (const name of names) {
    for (const pass of passes) {
      files["/pass.pdf"][0] = `${directory}/${pass}.pdf`;
      const result = { ...environment, browser: name, pass };
      if (both) result.pdfua1 = validation[pass];
      try {
        if (name === "safari") await safariCheck(url, result);
        else await playwrightCheck(name, url, result);
        result.keyboard = "passed";
      } catch (error) {
        result.keyboard = "failed";
        result.error = error.message;
        process.exitCode = 1;
      }
      console.log(result);
      if (both) await appendFile(`${directory}/checks.jsonl`, JSON.stringify(result) + "\n");
    }
  }
} finally {
  server.close();
}
