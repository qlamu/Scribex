# Scribex website

The [GitHub Pages site](https://qlamu.github.io/Scribex/) pairs each PDF with the Elixir script that generated it. To preview it locally, install Poppler for `pdftoppm` and run these commands from the repository root.

```sh
mix deps.get --only docs
bash website/build.sh
python3 -m http.server 8734 --bind 127.0.0.1 --directory tmp/site
```

Open [the local preview](http://127.0.0.1:8734/). Serve the site over HTTP so the source viewer can fetch the scripts.

Edit the site in `website/public` and the examples in `website/samples` and the bundled scripts listed in `website/build.sh`. Run the build again to regenerate the PDFs, PNG previews, source files and API documentation in `tmp/site`. The Studio invoice preview switches between two themes generated from the same script. The Departures and Trail guide examples each offer their own font and license downloads. The Website workflow builds and deploys these files on relevant changes to `main`.
