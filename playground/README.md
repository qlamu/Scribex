# Scribex playground

The [WebAssembly playground](../website/README.md#webassembly-playground)
on the website uses the same editor, examples and [renderer](lib/playground.ex)
as the local tool. It runs entirely in the browser. The instructions below
describe the local Python server.

With Elixir, Mix, Python 3 and Poppler's `pdftoppm` on your path, run
`mix deps.get --only dev --check-locked` once from the checkout, then
start the server with `python3 playground/server.py`. The server compiles the
checkout once at startup. Open <http://127.0.0.1:8735/> and press Ctrl+C
in the terminal to stop it. Restart after changing the library.

Edit the [poster](examples/poster.exs), [invoice](examples/invoice.exs)
or [story](examples/book.exs). Choose **Render PDF** or press Ctrl/Command
+ Enter. The preview shows the same PDF you can download. Switch examples
to compare drafts. **Reset** restores the selected example and reloading
the tab clears all edits.

Choose **Debug layout** to inspect margins, text bounds, table cells,
spacing and overflow in the preview and download. The switch preserves
your draft and selected page. If the source sets `debug: true`, remove
that option as well to generate a clean PDF.

## What you can write

Start with `Scribex.new()` and finish with `|> Scribex.render()`. Use
fully qualified calls with parentheses. For example, try changing the
margin, text and heading color.

```elixir
Scribex.new(size: :letter, margin: 36, page_numbers: true)
|> Scribex.paragraph("Field notes", style: :heading, color: "#193933")
|> Scribex.space(12)
|> Scribex.paragraph("A day in the orchard.", font: :times, size: 14)
|> Scribex.render()
```

- Flow content with `paragraph`, `space`, `table` and `add_page`.
  Position drawings with `text`, `line`, `rect` and `circle`.
- Use literal strings, numbers, booleans, supported atoms, lists,
  keyword options and tuples of two or three elements. Use built-in
  fonts and `:a4`, `:letter` or a size pair in points. See the fixed
  [list of supported names](lib/playground.ex) for options.
- Variables, arithmetic, interpolation, callbacks, imports, file operations
  and other Elixir code are outside the subset. Use a regular Mix project
  for the full Scribex API.

## Execution and limits

Keep this development tool local. It binds to IPv4 loopback, checks the
host and POST origin and processes one request at a time. Each render
starts a fresh Elixir VM in a temporary directory with a small environment.
The worker parses the source as data, maps names to a fixed vocabulary and
dispatches only allowed Scribex operations. It never evaluates user code.
Poppler rasterizes the generated PDF for the browser. The temporary files
are removed when the request finishes.

| Resource | Limit |
| --- | --- |
| UTF-8 input | 8 KiB |
| Pipeline | 64 steps between `new` and `render`, six levels of nested values |
| Numbers | 0–2000, page sides at least 72 points |
| Rendering | 5 seconds, one normal scheduler, 2 million heap words for the rendering process |
| PDF | 512 KiB, four pages including automatic breaks |
| Preview | 5 seconds, 1100 pixels on the longer side |

The heap check runs during garbage collection. It does not bound total VM
memory or native allocations. The PDF size check runs after assembly,
and the preview rejects a fifth page. The processes run with your OS
permissions. Do not expose this service to other users or the internet.

Run the integration tests with the Python reader dependencies pinned in
[CI](../.github/workflows/test.yml).

```sh
mix compile --warnings-as-errors
python3 -B playground/test_server.py
```
