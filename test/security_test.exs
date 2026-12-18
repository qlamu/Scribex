defmodule Scribex.SecurityTest do
  use ExUnit.Case, async: true
  alias Scribex, as: PDF

  @tag :tmp_dir
  test "invalid document options fail before writing and omit values from errors", %{tmp_dir: dir} do
    path = Path.join(dir, "original.pdf")
    File.write!(path, "original")

    for opts <- [
          [encrypt: [password: "secret"]],
          [pdfa: :a2b, permissions: [:print], owner_password: "secret"],
          [signature: [key: "secret"]],
          [title: "secret", title: "duplicate"],
          [{"password", "secret"}]
        ] do
      error = assert_raise ArgumentError, fn -> PDF.new(opts) end
      refute error.message =~ "secret"

      stream_error =
        assert_raise ArgumentError, fn ->
          PDF.write_stream!(path, opts, fn _ -> flunk("unexpected build") end)
        end

      assert stream_error.message == error.message
    end

    assert File.read!(path) == "original"
    assert File.ls!(dir) == ["original.pdf"]
  end

  @tag :reader
  @tag :tmp_dir
  test "external protection of finalized documents from both writers", %{tmp_dir: dir} do
    font = File.read!(Path.expand("../examples/DejaVuSans-subset.ttf", __DIR__))

    for {name, profile} <- [{"report", false}, {"archive", :a2b}] do
      opts = [pdfa: profile, title: "Dispatch register", page_numbers: [font: :body]]

      build = fn doc ->
        doc =
          doc
          |> PDF.register_font(:body, font)
          |> PDF.paragraph("Dispatch register", font: :body, size: 20, bookmark: true)
          |> PDF.add_page()
          |> PDF.paragraph("Receipt", font: :body, size: 20)

        if profile do
          doc
        else
          doc
          |> PDF.text_field(48, 96, "recipient", value: "Robin")
          |> PDF.attach_file("route.txt", "Gate seven")
        end
      end

      buffered = Path.join(dir, "#{name}-buffered.pdf")
      stream = Path.join(dir, "#{name}-stream.pdf")
      PDF.write!(buffered, build.(PDF.new([compress: false] ++ opts)))
      PDF.write_stream!(stream, opts, build)
    end

    {output, status} =
      System.cmd("python3", ["-B", Path.join(__DIR__, "read_security.py"), dir],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
