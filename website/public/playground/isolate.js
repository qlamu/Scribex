// GitHub Pages serves static files without custom response headers. Scope
// isolation to the playground document and its workers, leaving the gallery alone.
self.addEventListener("fetch", event => {
  const request = event.request;
  if (!request.url.startsWith(self.registration.scope)) return;
  if (request.mode !== "navigate" && request.destination !== "worker") return;

  event.respondWith((async () => {
    const response = await fetch(request);
    if (!response.ok) return response;
    const headers = new Headers(response.headers);
    headers.set("Cross-Origin-Opener-Policy", "same-origin");
    headers.set("Cross-Origin-Embedder-Policy", "require-corp");
    return new Response(response.body, { status: response.status, headers });
  })());
});
