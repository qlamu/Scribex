defmodule Scribex.Debug do
  @moduledoc false
  alias Scribex.{Layout, Tagging}

  # Emit guides in the same graphics context as their content. This keeps
  # translations, clips and page breaks intact without saving a layout tree.
  defp style(:margin), do: "0.86 0.12 0.46 RG 0.8 w [5 3] 0 d "
  defp style(:region), do: "0.47 0.23 0.86 RG 0.7 w [3 2] 0 d "
  defp style(:text), do: "0 0.6 0.86 RG 0.55 w "
  defp style(:cell), do: "0 0.65 0.38 RG 0.85 w "
  defp style(:space), do: "0.94 0.52 0 RG 0.75 w [1 2] 0 d "
  defp style(:overflow), do: "0.94 0.09 0.06 RG 1.5 w "

  defp outline(layout, kind, x, top, width, height) do
    ["q ", style(kind), Layout.rect_path(layout, x, top, width, height), "S Q\n"]
  end

  def page(layout) do
    width = Layout.width(layout)
    bottom = Layout.body_bottom(layout)

    [
      outline(layout, :margin, layout.left, layout.top, width, layout.height - 2 * layout.top),
      region(layout, layout.top, width, elem(layout.header, 0)),
      region(layout, bottom, width, elem(layout.footer, 0))
    ]
  end

  defp region(_, _, _, height) when height == 0, do: []

  defp region(layout, top, width, height),
    do: outline(layout, :region, layout.left, top, width, height)

  def box(doc, kind, x, top, width, height) do
    commands = outline(doc, kind, x, top, width, height)
    Layout.op(doc, Tagging.artifact(doc.tagged, commands))
  end

  def space(%{debug: true} = doc, height) when height > 0,
    do: box(doc, :space, doc.left, doc.cursor, Layout.width(doc), height)

  def space(doc, _), do: doc

  def column(%{debug: true, columns: %{top: top, width: width}} = doc) when doc.cursor > top,
    do: box(doc, :region, doc.left, top, width, doc.cursor - top)

  def column(doc), do: doc

  def text(doc, x, top, width, height, box) do
    # Positioned text may intentionally use the margins. Check it against
    # the physical page, and flowing lines against their allocated width too.
    overflow =
      x < -1.0e-8 or top < -1.0e-8 or x + width > doc.width + 1.0e-8 or
        top + height > doc.height + 1.0e-8 or (box > 0 and width > box + 1.0e-8)

    if overflow do
      # Keep a visible edge even when a line is entirely outside the page.
      inset = min(1, min(doc.width, doc.height) / 2)
      left = clamp(x, inset, doc.width - inset)
      right = clamp(x + width, inset, doc.width - inset)
      bottom = clamp(top + height, inset, doc.height - inset)
      top = clamp(top, inset, doc.height - inset)
      box(doc, :overflow, left, top, right - left, bottom - top)
    else
      box(doc, :text, x, top, width, height)
    end
  end

  defp clamp(value, lower, upper), do: max(lower, min(value, upper))

  def exceeds!(doc, message, dimension, requested, available) do
    if doc.debug do
      raise ArgumentError,
            "#{message} (#{dimension} needs #{Layout.number(requested)} pt, #{Layout.number(available)} pt available)"
    end

    raise ArgumentError, message
  end
end
