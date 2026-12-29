defmodule Mix.Tasks.ImmAssetStream.Gen.Edge do
  @shortdoc "Copies the asset edge function into your project"
  @moduledoc """
  Copies the edge function and the few lines its host needs. Files you already have are kept.

  Options: `--host` (cloudflare, deno, netlify, node or vercel; default cloudflare) and `--out`
  (default "edge").

  ## Examples

      mix imm_asset_stream.gen.edge --host cloudflare --out edge
  """
  use Mix.Task

  @hosts ~w(cloudflare deno netlify node vercel)

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [host: :string, out: :string])
    host = opts[:host] || "cloudflare"
    if host not in @hosts, do: Mix.raise("Unknown host #{host}. Use one of: #{Enum.join(@hosts, ", ")}")

    edge = Application.app_dir(:imm_asset_stream_ex, "priv/edge")

    [Path.join(edge, "asset_edge.js") | Path.wildcard(Path.join([edge, "hosts", host, "*"]))]
    |> Enum.each(&copy(&1, Path.join(opts[:out] || "edge", Path.basename(&1))))
  end

  defp copy(source, target) do
    case File.exists?(target) do
      true -> Mix.shell().info("kept #{target}")
      false -> Mix.Generator.copy_file(source, target)
    end
  end
end
