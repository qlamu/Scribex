# Render the same restricted examples natively for the gallery and parity tests.
Code.require_file("../../playground/lib/playground.ex", __DIR__)

for name <- ~w(poster invoice book) do
  path = "tmp/site/playground/examples/" <> name
  {:ok, pdf} = Playground.render(File.read!(path <> ".exs"))
  File.write!(path <> ".pdf", pdf)
end
