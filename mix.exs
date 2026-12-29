defmodule ImmAssetStream.MixProject do
  use Mix.Project

  def project do
    [
      app: :imm_asset_stream_ex,
      version: "0.1.0",
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      description:
        "Private, versioned file downloads on Waffle: signed grants, resumable streams and an edge function.",
      package: package(),
      docs: docs(),
      deps: deps()
    ]
  end

  def application, do: [extra_applications: [:logger, :crypto]]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # The app chooses the optional ones: S3, relaying S3 through the server, the ready-made catalog
  defp deps do
    [
      {:waffle, "~> 1.1 or ~> 2.0"},
      {:plug, "~> 1.16"},
      {:jason, "~> 1.4"},
      {:nimble_options, "~> 1.1"},
      {:telemetry, "~> 1.2"},
      {:ex_aws, "~> 2.5", optional: true},
      {:ex_aws_s3, "~> 2.5", optional: true},
      {:sweet_xml, "~> 0.7", optional: true},
      {:req, "~> 0.5", optional: true},
      {:ecto_sql, "~> 3.12", optional: true},
      {:ecto_sqlite3, "~> 0.17", only: :test},
      {:bandit, "~> 1.5", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => "https://github.com/Macioa/imm_asset_stream_ex"},
      files: ~w(lib priv docs .formatter.exs mix.exs README.md LICENSE)
    ]
  end

  defp docs, do: [main: "readme", extras: ["README.md" | Path.wildcard("docs/*.md")]]
end
