import { examples as loadExamples, renderPDF } from "./engine.js";

const byId = id => document.getElementById(id);
const debug = byId("debug");
const source = byId("source");
const example = byId("example");
const run = byId("run");
const reset = byId("reset");
const statusLine = byId("status");
const download = byId("download");
const preview = byId("preview");
const drafts = {};
let examples, pages, current;

function status(message, error = false) {
  statusLine.textContent = message;
  statusLine.classList.toggle("error", error);
}

function showPage(index) {
  current = index;
  preview.src = "data:image/png;base64," + pages[index];
  preview.alt = "Rendered page " + (index + 1);
  preview.hidden = false;
  byId("count").textContent = (index + 1) + " / " + pages.length;
  byId("prev").disabled = index === 0;
  byId("next").disabled = index === pages.length - 1;
  byId("pager").hidden = pages.length === 1;
}

function invalidate() {
  download.hidden = preview.hidden = byId("pager").hidden = true;
  download.removeAttribute("href");
  status("Edited. Render to update the preview.");
}

async function render(index = 0) {
  if (run.disabled) return;
  const input = source.value;
  debug.disabled = run.disabled = reset.disabled = example.disabled = true;
  byId("guides").hidden = !debug.checked;
  invalidate();
  status("Rendering locally…");
  try {
    const result = await renderPDF(input, debug.checked);
    if (source.value !== input) return;
    pages = result.pages;
    download.href = "data:application/pdf;base64," + result.pdf;
    download.hidden = false;
    showPage(Math.min(index, pages.length - 1));
    status("Rendered locally. Edit the source and press Ctrl or Command + Enter to try again.");
  } catch (error) {
    if (source.value === input) status(error.message, true);
  } finally {
    debug.disabled = run.disabled = reset.disabled = example.disabled = false;
  }
}

function load() {
  source.value = drafts[example.value] ?? examples[example.value];
  source.scrollTop = 0;
  render();
}

source.oninput = () => {
  drafts[example.value] = source.value;
  invalidate();
};
source.onkeydown = event => {
  if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
    event.preventDefault();
    render();
  }
};
byId("prev").onclick = () => showPage(current - 1);
byId("next").onclick = () => showPage(current + 1);
run.onclick = () => render();
debug.onchange = () => render(preview.hidden ? 0 : current);
example.onchange = load;
reset.onclick = () => {
  delete drafts[example.value];
  load();
};

run.disabled = reset.disabled = example.disabled = true;
loadExamples().then(data => {
  if (!data) return; // The website is reloading with cross-origin isolation.
  examples = data;
  const requested = new URLSearchParams(location.search).get("example");
  if (Object.hasOwn(examples, requested)) example.value = requested;
  run.disabled = source.disabled = false;
  load();
}).catch(error => status(error.message, true));
