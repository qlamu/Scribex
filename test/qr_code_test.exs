defmodule SimplePDF.QRCodeTest do
  use ExUnit.Case, async: true
  alias SimplePDF.QRCode

  # Independent module-grid checksums from ReportLab, one per possible mask.
  test "matches reference matrices across encoding modes and correction levels" do
    fixtures = [
      {"00123", 1, :l,
       {629_041_726, 3_796_188_010, 3_790_989_499, 1_575_012_031, 1_497_858_092, 575_638_107,
        939_026_585, 2_494_615_110}},
      {"EXP-00123456", 1, :m,
       {3_330_763_117, 29_112_377, 34_401_256, 3_189_360_108, 3_133_047_679, 3_249_965_320,
        3_556_862_922, 2_001_325_333}},
      {"Réception 📦", 3, :q,
       {3_852_803_893, 3_197_228_074, 1_906_319_318, 25_532_195, 3_808_743_982, 312_360_631,
        3_963_143_952, 1_860_122_103}},
      {"a.b", 7, :h,
       {418_397_869, 3_519_497_093, 1_680_983_216, 806_436_113, 3_933_131_482, 3_954_667_952,
        3_329_275_366, 1_514_348_603}}
    ]

    for {payload, version, level, checksums} <- fixtures do
      symbol = QRCode.encode!(payload, version: version, error_correction: level)
      assert :erlang.crc32(symbol.rows) == elem(checksums, symbol.mask)
    end
  end

  test "selects the smallest version for the chosen mode and preserves count boundaries" do
    for {char, limit} <- [{"9", 41}, {"A", 25}, {"x", 17}] do
      assert QRCode.encode!(String.duplicate(char, limit), error_correction: :l).version == 1
      assert QRCode.encode!(String.duplicate(char, limit + 1), error_correction: :l).version == 2
    end

    assert QRCode.encode!("").version == 1
    assert QRCode.encode!(String.duplicate("x", 2953), error_correction: :l).version == 40

    assert_raise ArgumentError, ~r/capacity/, fn ->
      QRCode.encode!(String.duplicate("x", 2954), error_correction: :l)
    end
  end

  test "PDF rectangles reconstruct each module with the correct orientation and white margin" do
    symbol = QRCode.encode!(<<0, 255, 1, 128>>)
    d = SimplePDF.new(size: {240, 180}, compress: false)
    result = SimplePDF.qr_code(d, 10, 20, symbol, module_size: 2)
    pdf = SimplePDF.render(result)

    assert pdf ==
             SimplePDF.render(SimplePDF.qr_code(d, 10, 20, <<0, 255, 1, 128>>, module_size: 2))

    assert pdf =~ "q 2 0 0 2 10 102 cm\n1 g 0 0 29 29 re f\n"
    refute pdf =~ "/Subtype /Image"
    refute pdf =~ "/Subtype /Type1"
    assert result.cursor == d.cursor

    painted =
      for [_, x, y, w] <- Regex.scan(~r/^(\d+) (\d+) (\d+) 1 re$/m, pdf),
          dx <- 0..(String.to_integer(w) - 1),
          into: MapSet.new() do
        {String.to_integer(x) + dx, String.to_integer(y)}
      end

    expected =
      for {row, i} <- Enum.with_index(symbol.rows),
          {1, x} <- Enum.with_index(:binary.bin_to_list(row)),
          into: MapSet.new() do
        {4 + x, symbol.modules - 5 - i}
      end

    assert painted == expected
  end

  test "rejects invalid or incompatible options" do
    d = SimplePDF.new()

    for opts <- [
          [version: 0],
          [version: 41],
          [error_correction: :z],
          [scale: 3],
          [module_size: 0]
        ] do
      assert_raise ArgumentError, fn -> SimplePDF.qr_code(d, 0, 0, "QR", opts) end
    end

    assert_raise ArgumentError, ~r/capacity/, fn ->
      QRCode.encode!(String.duplicate("a", 8), version: 1, error_correction: :h)
    end

    symbol = QRCode.encode!("QR")
    assert_raise ArgumentError, fn -> SimplePDF.qr_code(d, 0, 0, symbol, version: 2) end
  end
end
