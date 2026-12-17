#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=tmp/site
mkdir -p "$out/samples"
cp website/public/* "$out/"
cp examples/DejaVuSans-{subset.ttf,LICENSE.txt} examples/PirataOne-{Regular.ttf,OFL.txt} "$out/samples/"
SCRIBEX_SOURCE_REF="${GITHUB_SHA:-main}" mix docs --warnings-as-errors --formatter html --output "$out/docs"
for script in website/samples/*.exs examples/page_layouts.exs examples/invoice.exs examples/report.exs examples/images.exs examples/svg.exs examples/charts.exs examples/forms.exs examples/multilingual.exs examples/tagged.exs; do
  name=$(basename "$script" .exs)
  base="$out/samples/$name"
  mix run "$script" "$base.pdf"
  cp "$script" "$base.exs"
  pdftoppm -png -scale-to 1120 "$base.pdf" "$base"
done
base="$out/samples/invoice-print"
mix run examples/invoice.exs "$base.pdf" print
pdftoppm -png -scale-to 1120 "$base.pdf" "$base"
