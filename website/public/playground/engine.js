export async function examples() {
  document.getElementById("platform").textContent = "WebAssembly";
  if (!window.crossOriginIsolated) {
    if (!navigator.serviceWorker || navigator.serviceWorker.controller) {
      throw new Error("This playground needs browser isolation. Open it over HTTPS with service workers enabled.");
    }
    await navigator.serviceWorker.register("./isolate.js");
    await navigator.serviceWorker.ready;
    location.reload();
    return null;
  }

  const entries = await Promise.all(["poster", "invoice", "book"].map(async name => {
    const response = await fetch("./examples/" + name + ".exs");
    if (!response.ok) throw new Error("Could not load example " + name);
    return [name, await response.text()];
  }));
  return Object.fromEntries(entries);
}

async function generate(source, debug) {
  const { Popcorn } = await import("./runtime/index.mjs");
  const vm = new Popcorn({
    beam: { maxMemory: { desktop: "128M", mobile: "128M" } },
    timeoutsMs: { boot: 30000, appStartup: 10000 }
  });
  try {
    await vm.boot();
    const [status, value] = await vm.call("scribex", [source, debug], { timeoutMs: 5000 });
    if (status !== "ok") throw new Error(value);
    return value;
  } finally {
    vm.deinit();
  }
}

async function preview(pdf) {
  const pdfjs = await import("./pdfjs/pdf.min.mjs");
  pdfjs.GlobalWorkerOptions.workerSrc = new URL("./pdfjs/pdf.worker.min.mjs", import.meta.url).href;
  const task = pdfjs.getDocument({
    data: Uint8Array.from(atob(pdf), c => c.charCodeAt(0)),
    standardFontDataUrl: new URL("./pdfjs/standard_fonts/", import.meta.url).href,
    useSystemFonts: false
  });
  let timer;
  try {
    const timeout = new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error("Preview timed out. Try a smaller example.")), 5000);
    });
    return await Promise.race([task.promise.then(renderPages), timeout]);
  } finally {
    clearTimeout(timer);
    await task.destroy();
  }
}

async function renderPages(doc) {
  if (doc.numPages > 4) throw new Error("Keep the document to four pages, including automatic breaks.");
  const canvas = document.createElement("canvas");
  const pages = [];
  for (let i = 1; i <= doc.numPages; i++) {
    const page = await doc.getPage(i);
    const size = page.getViewport({ scale: 1 });
    const viewport = page.getViewport({ scale: 1100 / Math.max(size.width, size.height) });
    canvas.width = Math.ceil(viewport.width);
    canvas.height = Math.ceil(viewport.height);
    await page.render({ canvas, viewport }).promise;
    pages.push(canvas.toDataURL().split(",")[1]);
  }
  return pages;
}

export async function renderPDF(source, debug) {
  if (new TextEncoder().encode(source).length > 8192) throw new Error("Enter up to 8192 bytes of UTF-8.");
  const pdf = await generate(source, debug);
  return { pdf, pages: await preview(pdf) };
}
