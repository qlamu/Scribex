# Template cookbook

Run these commands from the Scribex repository. In a Mix project with Scribex
installed, download a script from the [gallery](https://qlamu.github.io/Scribex/#examples)
into `examples/` and use the same command. Each template uses built-in fonts.
For names outside their character set, [register a TrueType font](README.md#fonts-and-unicode)
and use it for both measurement and drawing.

## Magazine

```sh
mix run examples/journal.exs journal.pdf
```

Alpine Journal puts the title against the sky, then paints the ridges from
back to front. To change the landscape, edit the points passed to `ridge`.
Keep the first and last x coordinates at 0 and 420 so the silhouette reaches
both edges. The pines share one vector drawing. Change the `pine` callback to
redraw the entire forest, or change the placement widths to vary tree height.

The article starts on a new page. Its headline spans the page above two
columns with a 20-point gap. Remove `PDF.next_column()` to let a longer story
flow across the gutter automatically. For extra pages, replace the fixed
“02” and rule with a [repeating footer](README.md#repeating-page-headers-and-footers).

## Invoice

```sh
mix run examples/invoice.exs studio.pdf
mix run examples/invoice.exs print.pdf print
```

Edit `items` as service, quantity and unit rate in whole euros. The script
calculates each amount and the total before formatting the values. The
service column absorbs the space left by the three fixed numeric columns.
Right alignment keeps the decimal points in line. The total label spans
three cells so the amount sits directly under the last charge.

Switch themes to see how cell padding and line height affect the space left
for the thank-you note. The sample places its bottom rule and page label at
fixed coordinates. For a longer invoice, reserve a footer in `PDF.new/1` and
move those drawings into the footer callback so rows cannot overlap them.

## Résumé

```sh
mix run examples/resume.exs resume.pdf
```

Replace the contact details and add a tuple to `experience` for each job.
Each row gives one quarter of the space after the gap to the dates and
the rest to the job description. Try doubling a description. The next date
moves down with its job because the taller cell sets the row height.

Section rules use `Scribex.flow_block/3` so they move with the text and
reserve ten points above each label. The name is tagged as a first-level
heading and sections as second-level headings. Keep the entries in reading
order when rearranging the résumé and update `:lang` if you translate it.

## Certificate

```sh
mix run examples/certificate.exs certificate.pdf "Alexandra García de la Vega"
```

The page center anchors the title, name and seal. Try a short name and a
long one. The script measures the recipient in Times Italic, starting at
58 points and stepping down until the line leaves 80 points on each side.
It rejects an empty name or one that still exceeds the space at 28 points.

Change the school name and the initials inside `seal` together. The seal
rotates each ellipse around the same point in its own transform. The date
and instructor lines stay horizontal because each transform ends with its
callback.

## Ticket

```sh
mix run examples/pass.exs ticket.pdf
```

Set `ticket` to a short seat identifier. The stub prints it and the QR code
encodes it with the event prefix. Replace the prefix when changing events.
The clipped artwork ends above the dashed line so it cannot cover the stub.

Version 3 fixes the QR footprint at 37 modules including the quiet zone.
At three points per module the square occupies 111 points. If a longer
payload requires a larger version, check `symbol.modules * module_size`
against the available width and height and scan a printed proof.

## Financial report

```sh
mix run examples/financial_report.exs financial_report.pdf
```

Enter revenue and operating expenses as whole thousands of euros in
`quarters`. The two series share a scale so a taller orange bar shows a
loss. In Q3 the gap is 7, matching the table’s −7. Change the expense from
139 to 129 and the row shows a profit of 3. Annual profit rises from
€103,000 to €113,000.

The chart uses the full content width. Its 170-point flow block holds the
table below it. If you increase the chart height, reserve the same height
in the block. The annual figures belong in the table footer so they appear
once after the last period, even when the table spans pages.
