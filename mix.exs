defmodule Cinemux.MixProject do
  use Mix.Project

  def project do
    [
      app: :cinemux,
      version: "0.1.1",
      description: description(),
      package: package(),
      source_url: "https://github.com/derek-zhou/cinemux",
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:plug, ">= 1.16.0"},
      {:gettext, ">= 1.0.0"},
      {:ex_doc, ">= 0.0.0", only: :dev, runtime: false}
      # {:dep_from_hexpm, "~> 0.3.0"},
      # {:dep_from_git, git: "https://github.com/elixir-lang/my_dep.git", tag: "0.1.0"}
    ]
  end

  defp description() do
    "Cinemux is a simplistic web application framework"
  end

  defp package() do
    [
      # This option is only needed when you don't want to use the OTP application name
      licenses: ["MIT"],
      links: %{"GitHub" => "https://github.com/derek-zhou/cinemux"}
    ]
  end
end
