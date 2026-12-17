export async function examples() {
  const response = await fetch("/examples");
  if (!response.ok) throw new Error("Could not load examples. Restart the playground and reload.");
  return response.json();
}

export async function renderPDF(source) {
  const response = await fetch("/render", { method: "POST", body: source });
  if (!response.ok) throw new Error(await response.text());
  return response.json();
}
