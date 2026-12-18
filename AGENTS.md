# Working on Scribex

Scribex generates PDFs in pure Elixir. Keep the public API easy to use for a
one-page invoice and the streaming writer practical for large reports.

## Start each task

- Check `git status -sb`, the current branch and recent commits. A forked chat
  may describe an older checkout. Preserve unrelated work.
- Read the relevant parts of [README.md](README.md), [mix.exs](mix.exs), the
  implementation and its tests. Use [CHANGELOG.md](CHANGELOG.md) for release
  history and [ROADMAP.md](ROADMAP.md) for proposals. Work on the requested scope.
- Follow existing conventions. Explain significant design trade-offs briefly
  and call out any compatibility or performance risks.

## Library design

- Support the Elixir versions declared in `mix.exs` and tested in
  [CI](.github/workflows/test.yml). Keep PDF generation free of runtime
  dependencies, native extensions, network calls and external renderers.
  Documentation, rendering checks and website builds can use external tools.
- Preserve the documented 1.x functions, options, types and return values in
  `Scribex`, `Scribex.Code128` and `Scribex.QRCode`. Keep the compatibility
  checks in [public_api_test.exs](test/public_api_test.exs) intact.
- Keep document values immutable and opaque. Prefer pipeline-friendly functions,
  keyword options and explicit defaults. Use public accessors in examples.
  Add typespecs, ExDoc and runnable examples for public API changes.
- Start at [lib/scribex.ex](lib/scribex.ex) for the public API. Reuse the
  focused modules under [lib/scribex/](lib/scribex/) for implementation.
  Keep measurement and rendering consistent across text, tables and columns.
- Coordinates are points from the top left. Flowing content advances the
  cursor and paginates. Positioned drawing leaves the cursor in place.
  Respect margins, repeating regions and changing page sizes. Isolate graphics
  state across transforms, clips and callbacks.
- Preserve both buffered and streaming output. Prefer iodata, share resources
  and consume row streams once. Avoid retaining completed pages. Preserve the
  destination on a failed `write_stream!/3` call.
- Validate options and binary lengths before use. Bound allocations, escape
  PDF strings and identifiers, and avoid creating atoms from input. Give
  actionable errors. Document limits on supported input formats and scripts.

## Verify the change

Choose checks that exercise the change. Add focused regression tests for fixes
and cover invalid input, page boundaries and both writers where relevant.
For library changes, run the focused tests followed by the regular suite.

```sh
mix format --check-formatted
mix compile --warnings-as-errors
mix test --warnings-as-errors
```

For PDF output changes, run the independent reader suite. Install Poppler and
the Python packages pinned in CI. Inspect affected pages with `pdftoppm` and
check the generated files with libqpdf through `test/check_pdfs.py`.

```sh
mix test --warnings-as-errors --include reader
python3 test/check_pdfs.py tmp
```

For performance-sensitive work, compare both writers on the same input before
and after the change. Record throughput, file size and peak memory where useful.

```sh
mix run bench/large_table.exs buffered tmp/buffered.pdf 10000
mix run bench/large_table.exs stream tmp/stream.pdf 10000
```

For reference documentation, packaging or release work, use the relevant
steps below. The package check installs the archive contents offline and runs
the bundled examples.

```sh
mix deps.get --only docs --check-locked
mix docs --warnings-as-errors
mkdir -p tmp
mix hex.build --output tmp/scribex.tar
elixir test/check_package.exs tmp/scribex.tar
```

## Documentation and releases

- Update the README, examples and changelog for user-visible changes. Keep
  the MIT license, attribution notices and AI disclosure intact.
- For the [website](website/README.md), edit `website/public` and the example
  scripts. Use Scribex-generated PDFs with their actual source. Preserve the
  warm paper background, orange accents and serif headings. Rebuild with
  `bash website/build.sh` and check desktop and mobile layouts. Generated
  output in `tmp/site` stays out of Git.
- Follow semantic versioning. When preparing a release, check the version,
  changelog, installation snippets, source links and website together.
  Distinguish a local package build, a Git tag and publication to Hex.
  Pushing a `vX.Y.Z` tag runs the [release workflow](.github/workflows/release.yml),
  which publishes to Hex once the tag matches `@version`, the changelog and
  the README snippet, the commit is on `main` and the full test suite passes.
  Treat pushing a version tag as publishing.
- Commit, push, tag or publish only when requested. Stage the intended files.
  After a push, verify the remote commit and applicable GitHub Actions runs.
- Summarize the result, public API changes, checks run, skipped checks and
  remaining limitations. Include a usage example for new functionality.
