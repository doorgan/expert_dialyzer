defmodule ExpertDialyzer.MixProject do
  use Mix.Project

  def project do
    [
      app: :expert_dialyzer,
      version: "0.1.0",
      elixir: "~> 1.15",
      deps: [{:dialyxir, "~> 1.4", runtime: false}]
    ]
  end
end
