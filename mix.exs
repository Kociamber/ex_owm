defmodule ExOwm.Mixfile do
  use Mix.Project
  @version "2.2.0"
  @github_url "https://github.com/Kociamber/ex_owm"

  def project do
    [
      app: :ex_owm,
      name: "ExOwm",
      version: @version,
      elixir: "~> 1.17",
      description: "OpenWeatherMap API Elixir client.",
      source_url: @github_url,
      homepage_url: @github_url,
      package: [
        maintainers: ["Rafał Kociszewski", "Joe Eifert"],
        licenses: ["MIT"],
        links: %{"GitHub" => @github_url},
        files: ~w(lib mix.exs README.md LICENSE.md CHANGELOG.md UPGRADE.md .formatter.exs)
      ],
      dialyzer: [
        plt_file: {:no_warn, "priv/plts/project.plt"},
        format: :dialyxir,
        paths: ["_build/dev/lib/ex_owm/ebin"]
      ],
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      docs: [
        main: "readme",
        source_ref: "v#{@version}",
        extras: [
          "README.md",
          "guides/caching.md",
          "guides/testing.md",
          "guides/telemetry.md",
          "UPGRADE.md",
          "CHANGELOG.md",
          "LICENSE.md"
        ],
        groups_for_extras: [Guides: ~r"^guides/"]
      ]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :runtime_tools],
      mod: {ExOwm.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:bypass, "~> 2.1", only: :test},
      {:credo, "~> 1.7.15", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},
      {:jason, "~> 1.4"},
      {:mox, "~> 1.0", only: :test},
      {:nebulex, "~> 2.6"},
      {:req, "~> 0.6 and >= 0.6.2"},
      {:shards, "~> 1.1"},
      {:telemetry, "~> 1.0"}
    ]
  end
end
