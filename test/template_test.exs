defmodule Scribex.TemplateTest do
  use ExUnit.Case, async: true
  @moduletag :tmp_dir

  defp run_example(dir, name, args) do
    script = Path.expand("../examples/#{name}.exs", __DIR__)
    path = Path.join(dir, "#{name}.pdf")
    args = ["-pa", Application.app_dir(:scribex, "ebin"), script, path | args]
    System.cmd("elixir", args, stderr_to_stdout: true)
  end

  test "the certificate rejects blank or oversized names before writing", %{tmp_dir: dir} do
    for name <- ["  ", String.duplicate("W", 60)] do
      {output, status} = run_example(dir, "certificate", [name])
      assert status != 0
      assert output =~ "provide a nonempty name"
      refute File.exists?(Path.join(dir, "certificate.pdf"))
    end
  end

  @tag :reader
  test "the templates keep their page counts, reading order and totals", %{tmp_dir: dir} do
    recipient = "Alexandra García de la Vega"

    for name <- ~w(journal invoice resume certificate pass financial_report) do
      args = if name == "certificate", do: [recipient], else: []
      {output, status} = run_example(dir, name, args)
      assert status == 0, output
    end

    {output, status} =
      System.cmd("python3", [Path.join(__DIR__, "read_templates.py"), dir, recipient],
        stderr_to_stdout: true
      )

    assert status == 0, output
  end
end
