# Scribex website

The [GitHub Pages site](https://qlamu.github.io/Scribex/) pairs each PDF with the Elixir script that generated it. The website build uses Elixir 1.20.4, OTP 29.0.6, Node 24, npm, a C compiler and Poppler's `pdftoppm`. These versions match the Website workflow. Scribex itself still supports Elixir 1.15+. Run from the repository root.

```sh
mix local.hex --force
mix local.rebar --force
mix deps.get --only docs --check-locked
(cd website/wasm && mix deps.get --check-locked && npm ci --ignore-scripts --omit=optional)
bash website/build.sh
python3 -m http.server 8734 --bind 127.0.0.1 --directory tmp/site
```

Open [the local preview](http://127.0.0.1:8734/). Serve the site over HTTP so the source viewer can fetch the scripts.

Edit the site in `website/public` and the scripts in `examples` listed in `website/build.sh`. Each template button in `website/public/index.html` links to a recipe in [the cookbook](../COOKBOOK.md) through its `data-recipe` heading ID. Run the build again to regenerate the PDFs, PNG previews, source files and API documentation in `tmp/site`. The Studio invoice preview switches between two themes generated from the same script. The Departures and Trail guide examples each offer their own font and license downloads. The Website workflow builds and deploys these files on relevant changes to `main`.

## WebAssembly playground

Open [the playground](http://127.0.0.1:8734/playground/) or choose a design
under **Try Scribex**. The first visit may reload once. The gallery loads
small thumbnails made with native Scribex. Only the playground loads
[Popcorn](https://github.com/software-mansion/popcorn) and PDF.js.

- The separate [Mix project](wasm/mix.exs) packages the checkout, the
  [restricted renderer](../playground/lib/playground.ex) and a GenServer.
  The website and [local editor](../playground/README.md) share their
  HTML, CSS, controls and three example scripts. The browser replaces
  the Python endpoints with [engine.js](public/playground/engine.js).
- **Debug layout** sends a boolean alongside the source to the same
  renderer. The guides are part of the preview and the downloaded PDF.
- Each render boots a new worker with 128 MiB of Wasm linear memory.
  After startup the render call has five seconds. The worker is terminated
  on success or failure. PDF.js previews up to four pages from the same
  bytes used for downloads. The linear memory limit excludes the browser
  UI and PDF.js. No source or PDFs are sent to a rendering service.
- Use HTTPS or localhost. Popcorn requires cross-origin isolation. On
  static hosts without isolation headers, a [service worker](public/playground/isolate.js)
  scoped to `playground/` adds them to the document and workers. Blocking
  service workers in that case prevents the playground from starting.
  Keep the trailing slash on the playground URL and serve the generated
  directory intact, including the hashed runtime archives.

With the preview server running and Chrome installed, run
`node website/wasm/test.mjs` from the repository root. Pass a different
site root URL as its first argument to test a project subpath. The test
renders each example at desktop and mobile widths, compares downloaded
pages with the native PDFs using Poppler and checks recovery from invalid
input. Screenshots and downloads go to `tmp/browser`.
