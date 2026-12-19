defmodule Scribex.MultipartTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF
  alias Scribex.Multipart

  doctest Multipart

  defp storage(overrides \\ []) do
    Keyword.merge(
      [
        part_size: 128,
        start: fn ->
          send(self(), :started)
          {:ok, :upload}
        end,
        upload_part: fn :upload, number, bytes ->
          send(self(), {:part, number, bytes})
          {:ok, "tag-#{number}"}
        end,
        complete: fn :upload, receipts ->
          send(self(), :completed)
          {:ok, receipts}
        end,
        abort: fn :upload ->
          send(self(), :aborted)
          :ok
        end
      ],
      overrides
    )
  end

  @tag :tmp_dir
  test "parts preserve every byte through exact boundaries, short tails and oversized chunks", %{
    tmp_dir: dir
  } do
    build = fn doc ->
      doc |> PDF.paragraph("First") |> PDF.add_page() |> PDF.paragraph("Second")
    end

    path = Path.join(dir, "reference.pdf")
    opts = [page_numbers: true, tagged: true]
    PDF.write_stream!(path, opts, build)
    expected = File.read!(path)
    size = byte_size(expected)

    for part_size <- [128, size, size - 1, size + 1] do
      assert {:ok, receipts} = Multipart.upload(storage(part_size: part_size), opts, build)
      assert_received :started
      assert_received :completed
      refute_received :aborted
      count = div(size + part_size - 1, part_size)
      assert receipts == for(n <- 1..count, do: {n, "tag-#{n}"})

      bytes =
        for n <- 1..count do
          assert_received {:part, ^n, part}
          assert byte_size(part) == min(part_size, size - (n - 1) * part_size)
          part
        end

      refute_received {:part, _, _}
      assert IO.iodata_to_binary(bytes) == expected
      File.write!(Path.join(dir, "object-#{part_size}.pdf"), bytes)
    end
  end

  test "invalid configuration and start failure do not open a row source or abort" do
    build = fn _ -> flunk("unexpected build") end

    for opts <- [[part_size: 0], [part_size: 1.5], [abort: nil], [complete: & &1], [bad: true]] do
      assert_raise ArgumentError, fn -> Multipart.upload(storage(opts), build) end
    end

    assert_raise ArgumentError, fn -> Multipart.upload(storage(), [pdfua: :ua1], build) end

    assert {:error, :denied} =
             Multipart.upload(storage(start: fn -> {:error, :denied} end), build)

    refute_received :started
    refute_received :aborted
  end

  test "failed part stops generation, releases the rows and aborts once" do
    rows =
      Stream.resource(
        fn -> 1 end,
        fn
          100 -> flunk("consumed the remaining rows")
          n -> {[[n]], n + 1}
        end,
        fn n -> send(self(), {:closed, n}) end
      )

    part = fn :upload, 1, _ -> {:error, :offline} end
    opts = [size: {180, 130}, margin: 20]

    assert {:error, :offline} =
             Multipart.upload(
               storage(upload_part: part),
               opts,
               &PDF.table(&1, [{"Row", 80}], rows)
             )

    assert_received {:closed, n}
    assert n < 100
    assert_received :aborted
    refute_received :aborted
    refute_received :completed
  end

  test "failure to finalize the PDF aborts the partial upload and preserves the exception" do
    assert_raise ArgumentError, ~r/unknown destination/, fn ->
      Multipart.upload(storage(), fn doc ->
        doc |> PDF.paragraph([{"jump", link: "#missing"}]) |> PDF.add_page()
      end)
    end

    assert_received {:part, 1, _}
    assert_received :aborted
    refute_received :completed
    refute_received :aborted
  end

  test "a short part, completion or cleanup can fail" do
    last = storage(part_size: 100_000, upload_part: fn _, _, _ -> {:error, :last} end)
    assert {:error, :last} = Multipart.upload(last, & &1)
    assert_received :aborted
    refute_received :completed

    failed = storage(complete: fn _, _ -> {:error, :expired} end)
    assert {:error, :expired} = Multipart.upload(failed, & &1)
    assert_received :aborted
    both = Keyword.put(failed, :abort, fn _ -> {:error, :unreachable} end)
    assert {:error, {:abort_failed, :expired, :unreachable}} = Multipart.upload(both, & &1)

    assert_raise RuntimeError, "original", fn ->
      Multipart.upload(Keyword.put(both, :abort, fn _ -> raise "cleanup" end), fn _ ->
        raise "original"
      end)
    end
  end
end
