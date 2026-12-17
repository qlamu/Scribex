export async function examples() {
  const response = await fetch("/examples");
  if (!response.ok) throw new Error("Could not load examples. Restart the playground and reload.");
  return response.json();
}

export async function renderPDF(source, debug) {
  const response = await fetch("/render", {
    method: "POST", body: source, headers: { "X-Scribex-Debug": String(debug) }
  });
  if (!response.ok) throw new Error(await response.text());
  return response.json();
}
