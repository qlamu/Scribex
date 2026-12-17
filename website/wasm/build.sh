#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
out=../../tmp/site/playground
pdfjs=node_modules/pdfjs-dist
MIX_BUILD_ROOT="$PWD/_build" MIX_ENV=prod mix popcorn.cook --out-dir "$out/runtime"
mkdir -p "$out/pdfjs" "$out/examples"
cp ../public/playground/*.js ../public/mark.svg ../../playground/{index.html,style.css,app.js} "$out/"
cp ../../playground/examples/*.exs "$out/examples/"
cp "$pdfjs"/build/{pdf.min.mjs,pdf.worker.min.mjs} "$pdfjs"/LICENSE "$out/pdfjs/"
cp -R "$pdfjs/standard_fonts" "$out/pdfjs/"
cp deps/popcorn/LICENSE "$out/runtime/"
cp NOTICE "$out/runtime/"
cp deps/brotli/LICENSE "$out/runtime/LICENSE-brotli"
cp ../../LICENSE "$out/LICENSE"
cd ../..
mix run --no-compile website/wasm/samples.exs
for name in poster invoice book; do
  base="tmp/site/playground/examples/$name"
  pdftoppm -singlefile -png -scale-to 480 "$base.pdf" "$base"
done
