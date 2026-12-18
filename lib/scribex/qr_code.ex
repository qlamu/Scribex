defmodule Scribex.QRCode do
  @moduledoc """
  QR Code Model 2 symbols, versions 1 to 40. Uses one numeric, alphanumeric or
  byte segment and evaluates all eight masks. Non-ASCII UTF-8 text carries an
  ECI 26 designator. Other binaries are encoded as raw bytes.
  """
  alias Scribex.Layout
  alias Scribex.QRCode.{Codewords, Matrix}
  @quiet 4
  @enforce_keys [:rows, :version, :mask, :modules, :error_correction]
  defstruct @enforce_keys
  @typedoc "Error correction level, from low to high."
  @type level :: :l | :m | :q | :h
  @typedoc "Encoded QR symbol. Rows omit the quiet zone included in the module count."
  @type t :: %__MODULE__{
          rows: [binary()],
          version: 1..40,
          mask: 0..7,
          modules: pos_integer(),
          error_correction: level()
        }

  @doc """
  Encode a payload. Options are `:error_correction` (default `:m`) and
  `:version` (default `:auto`, the smallest version that fits the segment).
  `modules` measures the full side including the four-module quiet zone at
  each edge. Each row contains one byte (0 or 1) per symbol module, top first.
  Reuse the result with `Scribex.qr_code/5`.

      iex> symbol = Scribex.QRCode.encode!("HELLO", error_correction: :m)
      iex> {symbol.version, length(symbol.rows), symbol.modules}
      {1, 21, 29}
  """
  @spec encode!(binary(), keyword()) :: t()
  def encode!(data, opts \\ []) when is_binary(data) do
    opts = Keyword.validate!(opts, error_correction: :m, version: :auto)
    level = opts[:error_correction]
    {version, words} = Codewords.encode(data, level, opts[:version])
    {mask, rows} = Matrix.build(version, level, words)

    %__MODULE__{
      version: version,
      error_correction: level,
      mask: mask,
      rows: rows,
      modules: length(rows) + 2 * @quiet
    }
  end

  @doc false
  @spec draw(Scribex.t(), number(), number(), t(), keyword()) :: Scribex.t()
  def draw(doc, x, y, symbol, opts) do
    opts = Keyword.validate!(opts, module_size: 3)
    unit = Layout.positive!(opts[:module_size], :module_size)
    # Integer local coordinates keep every run on the same module grid.
    rectangles =
      symbol.rows
      |> Enum.with_index()
      |> Enum.map(fn {row, i} ->
        y = symbol.modules - @quiet - 1 - i

        {runs, _} =
          row
          |> :binary.split(<<0>>, [:global])
          |> Enum.map_reduce(@quiet, fn
            <<>>, x ->
              {[], x + 1}

            dark, x ->
              length = byte_size(dark)

              {[
                 Integer.to_string(x),
                 " ",
                 Integer.to_string(y),
                 " ",
                 Integer.to_string(length),
                 " 1 re\n"
               ], x + length + 1}
          end)

        [runs, "f\n"]
      end)

    side = Integer.to_string(symbol.modules)

    Layout.op(doc, [
      "q ",
      Layout.number(unit),
      " 0 0 ",
      Layout.number(unit),
      " ",
      Layout.number(x),
      " ",
      Layout.number(doc.height - y - symbol.modules * unit),
      " cm\n1 g 0 0 ",
      side,
      " ",
      side,
      " re f\n0 g\n",
      rectangles,
      "Q\n"
    ])
  end
end
