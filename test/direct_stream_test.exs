defmodule Scribex.DirectStreamTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @small [size: {180, 130}, margin: 20, page_numbers: true]

  defp collect(chunks, data), do: {:ok, [data | chunks]}

  defp rows(owner) do
    Stream.resource(
      fn ->
        send(owner, :opened)
        1
      end,
      fn
        101 ->
          {:halt, 101}

        n ->
          send(owner, {:row, n})
          {[[n]], n + 1}
      end,
      fn n -> send(owner, {:closed, n}) end
    )
  end

  test "a slow client pauses the current row source and disconnect releases it" do
    owner = self()
    source = rows(owner)

    task =
      Task.async(fn ->
        sink = fn
          :start, <<"%PDF", _::binary>> ->
            {:ok, :open}

          :open, data ->
            assert IO.iodata_to_binary(data) =~ "endstream"
            send(owner, :waiting)

            receive do
              :disconnect -> {:error, :closed}
            end
        end

        PDF.stream_to(:start, sink, @small, &PDF.table(&1, [{"Row", 80}], source))
      end)

    assert_receive :waiting, 2000
    assert_received :opened
    assert_received {:row, 1}
    refute_received {:row, 100}
    send(task.pid, :disconnect)
    assert Task.await(task) == {:error, :closed, :open}
    assert_received {:closed, next}
    assert next < 100
    refute_received {:row, ^next}
    refute_received :opened
  end

  test "an exception in the sink releases rows and propagates unchanged" do
    source = rows(self())

    sink = fn
      0, _ -> {:ok, 1}
      1, _ -> raise "transport failure"
    end

    assert_raise RuntimeError, "transport failure", fn ->
      PDF.stream_to(0, sink, @small, &PDF.table(&1, [{"Row", 80}], source))
    end

    assert_received {:closed, _}
    refute_received {:row, 100}
  end

  test "invalid options, callback results and failed header writes stop before building" do
    build = fn _ -> flunk("unexpected build") end

    assert_raise ArgumentError, fn ->
      PDF.stream_to(
        nil,
        fn _, _ -> flunk("unexpected write") end,
        [pdfa: :a2b, pdfua: :ua1],
        build
      )
    end

    assert_raise ArgumentError, ~r/chunk callback/, fn ->
      PDF.stream_to(nil, fn _, _ -> :ok end, build)
    end

    assert {:error, :closed, 0} = PDF.stream_to(0, fn _, _ -> {:error, :closed} end, build)
  end

  test "finalization errors propagate after page delivery and the tail can fail" do
    sink = fn n, data ->
      send(self(), {:chunk, n, IO.iodata_to_binary(data)})
      {:ok, n + 1}
    end

    assert_raise ArgumentError, ~r/unknown destination/, fn ->
      PDF.stream_to(0, sink, fn doc ->
        doc |> PDF.paragraph([{"jump", link: "#missing"}]) |> PDF.add_page()
      end)
    end

    assert_received {:chunk, 0, <<"%PDF", _::binary>>}
    assert_received {:chunk, 1, page}
    assert page =~ "endstream"
    refute_received {:chunk, _, _}

    reject_tail = fn n, data ->
      if IO.iodata_to_binary(data) =~ "%%EOF", do: {:error, :full}, else: {:ok, n + 1}
    end

    assert {:error, :full, 2} = PDF.stream_to(0, reject_tail, & &1)
  end

  test "a document belongs to one active builder and cannot replay a page" do
    assert_raise ArgumentError, ~r/reused/, fn ->
      PDF.stream_to([], &collect/2, fn doc ->
        PDF.add_page(doc)
        doc
      end)
    end

    assert {:ok, _} =
             PDF.stream_to([], &collect/2, fn doc ->
               send(self(), {:saved, doc})

               assert_raise ArgumentError, ~r/supplied document/, fn ->
                 PDF.stream_to([], &collect/2, fn _ -> doc end)
               end

               Task.async(fn ->
                 assert_raise ArgumentError, ~r/calling process/, fn -> PDF.add_page(doc) end
               end)
               |> Task.await()

               PDF.paragraph(doc, "Done")
             end)

    assert_received {:saved, old}
    assert_raise ArgumentError, ~r/calling process/, fn -> PDF.add_page(old) end
  end

  @tag :tmp_dir
  test "direct chunks reassemble to the file writer's tagged PDF with forward links and totals",
       %{tmp_dir: dir} do
    path = Path.join(dir, "direct.pdf")
    opts = [tagged: true, table_of_contents: true] ++ @small

    build = fn doc ->
      doc
      |> PDF.paragraph([{"See end", link: "#end"}], bookmark: "Start")
      |> PDF.add_page()
      |> PDF.paragraph("End", id: "end", bookmark: true)
    end

    assert {:ok, chunks} = PDF.stream_to([], &collect/2, opts, build)
    File.write!(path, Enum.reverse(chunks))
    file = Path.join(dir, "file.pdf")
    PDF.write_stream!(file, opts, build)
    assert File.read!(path) == File.read!(file)
  end
end
