defmodule SimplePDF.Code128Test do
  use ExUnit.Case, async: true
  alias SimplePDF.Code128

  test "start, weighted checksum and stop for text, controls and digit pairs" do
    assert Code128.encode!("AIM").codewords == [104, 33, 41, 45, 45, 106]
    assert Code128.encode!(<<0, 31>>).codewords == [103, 64, 95, 48, 106]
    assert Code128.encode!(<<127>>).codewords == [104, 95, 96, 106]
    assert Code128.encode!("0123456789").codewords == [105, 1, 23, 45, 67, 89, 73, 106]
  end

  test "one control can shift temporarily and numeric runs can latch" do
    assert Code128.encode!("ab\x01cd").codewords == [104, 65, 66, 98, 65, 67, 68, 53, 106]

    assert Code128.encode!("EXP-00123456").codewords ==
             [104, 37, 56, 48, 13, 99, 0, 12, 34, 56, 53, 106]
  end

  test "vector geometry includes both quiet zones and the stop's final bar" do
    symbol = Code128.encode!("AIM")
    assert symbol.modules == 88
    doc = SimplePDF.new(size: {200, 150}, compress: false)
    result = SimplePDF.code128(doc, 20, 15, symbol, height: 30, module_width: 1.5)
    pdf = SimplePDF.render(result)

    assert pdf ==
             SimplePDF.render(
               SimplePDF.code128(doc, 20, 15, "AIM", height: 30, module_width: 1.5)
             )

    assert pdf =~ "q 1.5 0 0 30 20 105 cm\n1 g 0 0 88 1 re f\n0 g\n"
    assert pdf =~ "10 0 2 1 re\n13 0 1 1 re\n16 0 1 1 re\n"
    assert pdf =~ "76 0 2 1 re\nf Q\n"
    assert length(:binary.matches(pdf, " 1 re\n")) == 19
    refute pdf =~ "/Subtype /Image"
    refute pdf =~ "/Subtype /Type1"
    assert SimplePDF.render(doc) != pdf
  end

  test "invalid payloads and dimensions fail explicitly" do
    for data <- ["", "café", <<128>>],
        do: assert_raise(ArgumentError, fn -> Code128.encode!(data) end)

    for opts <- [[height: 0], [module_width: -1], [scale: 2]] do
      assert_raise ArgumentError, fn -> SimplePDF.code128(SimplePDF.new(), 0, 0, "X", opts) end
    end
  end
end
