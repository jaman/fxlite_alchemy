defmodule FxliteAlchemy.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :fxlite_alchemy,
      version: @version,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: description(),
      package: package(),
      name: "FxliteAlchemy"
    ]
  end

  def application do
    [
      extra_applications: [:logger, :xmerl, :inets, :ssl, :public_key, :crypto],
      mod: {FxliteAlchemy.Application, []}
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp description do
    """
    Native Elixir client for the FXCM fxlite (FXConnectLite/PDAS) trading
    platform protocol. Terminal discovery, session login, and historical
    price data with no external SDK dependencies.
    """
  end

  defp package do
    [
      name: "fxlite_alchemy",
      files: ~w(lib .formatter.exs mix.exs README.md),
      licenses: ["MIT"]
    ]
  end
end
