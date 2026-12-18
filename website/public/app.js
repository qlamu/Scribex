const $ = selector => document.querySelector(selector);
const all = selector => Array.from(document.querySelectorAll(selector));
const tabs = all(".tabs button");
const sheets = all(".sheet");
const menu = $(".menu");

function toggleMenu(open) {
  menu.setAttribute("aria-expanded", String(open));
  $("#nav").classList.toggle("open", open);
}
menu.addEventListener("click", () => toggleMenu(menu.getAttribute("aria-expanded") !== "true"));
document.addEventListener("click", event => {
  if (!menu.contains(event.target)) toggleMenu(false);
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
    toggleMenu(false);
    menu.focus();
  }
});

let front = 0;
function rotate(step) {
  front = (front + step + sheets.length) % sheets.length;
  const active = sheets[front];
  sheets.forEach((sheet, i) => {
    const side = ["center", "left", "right"][(i - front + sheets.length) % sheets.length];
    sheet.className = "sheet " + side;
  });
  $(".current").href = active.href;
  $(".current span").textContent = tabs.find(tab => tab.dataset.id === active.dataset.id).textContent;
}
all(".pager button").forEach(button => button.onclick = () => rotate(Number(button.dataset.step)));

// Keep source text intact for copying. Only add presentation spans to the DOM.
function highlight(node, text) {
  const token = /#[^\n]*|"(?:\\.|[^"\\])*"|:[a-z_]\w*|\b(?:alias|do|end|fn|if|for|PDF|Scribex)\b|\|>/g;
  node.replaceChildren();
  let start = 0;
  for (const match of text.matchAll(token)) {
    node.append(text.slice(start, match.index));
    const part = document.createElement("span");
    part.className = ({"#": "comment", '"': "str", ":": "atom"})[match[0][0]] || "kw";
    part.textContent = match[0];
    node.append(part);
    start = match.index + match[0].length;
  }
  node.append(text.slice(start));
}
for (const node of all(".start pre code")) highlight(node, node.textContent);

let selected, page;
const [previous, next] = all(".pages button");
function preview(number) {
  page = number;
  const id = selected.dataset.id;
  const invoice = id === "invoice";
  const count = invoice || ["journal", "page_layouts", "report", "advanced_tables"].includes(id) ? 2 : 1;
  const sample = invoice && page === 2 ? "invoice-print" : id;
  const label = invoice ? ["Studio", "Print"][page - 1] + " theme" : page + " / " + count;
  all(".open-pdf").forEach(link => link.href = "samples/" + sample + ".pdf");
  $("#preview").src = "samples/" + sample + "-" + (invoice ? 1 : page) + ".png";
  $("#preview").alt = id === "tagged"
    ? "Open The marsh loop, a medieval trail guide with an illustrated route map and a table of stops"
    : selected.textContent + " " + label;
  $(".pages span").textContent = label;
  previous.setAttribute("aria-label", invoice ? "Previous theme" : "Previous page");
  next.setAttribute("aria-label", invoice ? "Next theme" : "Next page");
  previous.disabled = page === 1;
  next.disabled = page === count;
}
previous.onclick = () => preview(page - 1);
next.onclick = () => preview(page + 1);

async function showExample(tab) {
  selected = tab;
  const id = tab.dataset.id;
  const file = id + ".exs";
  const recipe = tab.dataset.recipe;
  $("#recipe").hidden = !recipe;
  if (recipe) $("#recipe").href = "docs/cookbook.html#" + recipe;
  $("#download").href = "samples/" + file;
  tabs.forEach(item => item.setAttribute("aria-pressed", String(item === tab)));
  $("#example-link").href = "https://github.com/qlamu/Scribex/blob/main/examples/" + file;
  $("#tagging-note").hidden = id !== "tagged";
  const { font, license } = tab.dataset;
  $("#example-font").hidden = !font;
  if (font) {
    $("#font-file").textContent = font;
    $("#font-file").href = "samples/" + font;
    $("#font-license").href = "samples/" + license;
  }
  $("#file").textContent = file;
  preview(1);
  const source = $("#source");
  const copy = $('[data-copy="source"]');
  source.textContent = "Loading source…";
  copy.disabled = true;
  try {
    const response = await fetch("samples/" + file);
    if (!response.ok) throw new Error("Missing source");
    const code = await response.text();
    if (selected !== tab) return;
    highlight(source, code);
    source.parentElement.scrollTo(0, 0);
    copy.disabled = false;
  } catch {
    if (selected === tab) source.textContent = "Source unavailable. Use the GitHub link below.";
  }
}
tabs.forEach(tab => tab.onclick = () => showExample(tab));
showExample(tabs[0]);

for (const button of all("[data-copy]")) {
  const label = button.firstChild;
  const original = label.textContent;
  let timeout;
  button.onclick = async () => {
    const code = document.getElementById(button.dataset.copy);
    try {
      await navigator.clipboard.writeText(code.textContent);
      label.textContent = "Copied ";
    } catch {
      const range = document.createRange();
      range.selectNodeContents(code);
      const selection = getSelection();
      selection.removeAllRanges();
      selection.addRange(range);
      label.textContent = "Text selected ";
    }
    clearTimeout(timeout);
    timeout = setTimeout(() => label.textContent = original, 1800);
  };
}
