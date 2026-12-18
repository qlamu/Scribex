#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=tmp/site
# Popcorn's newer OTP must not replace the local playground's dev BEAMs.
export MIX_BUILD_ROOT="$PWD/tmp/website-build"
mkdir -p "$out/samples"
cp website/public/*.{html,css,js,svg} "$out/"
cp examples/DejaVuSans-{subset.ttf,LICENSE.txt} examples/PirataOne-{Regular.ttf,OFL.txt} "$out/samples/"
SCRIBEX_SOURCE_REF="${GITHUB_SHA:-main}" mix docs --warnings-as-errors --formatter html --output "$out/docs"
mix compile --warnings-as-errors
templates=(journal invoice resume certificate pass financial_report)
examples=(page_layouts report advanced_tables images svg charts forms multilingual tagged)
for name in "${templates[@]}" "${examples[@]}"; do
  script="examples/$name.exs"
  base="$out/samples/$name"
  mix run --no-compile "$script" "$base.pdf"
  cp "$script" "$base.exs"
  pdftoppm -png -scale-to 1120 "$base.pdf" "$base"
done
base="$out/samples/invoice-print"
mix run --no-compile examples/invoice.exs "$base.pdf" print
pdftoppm -png -scale-to 1120 "$base.pdf" "$base"

bash website/wasm/build.sh
