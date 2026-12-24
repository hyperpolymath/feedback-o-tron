# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.MixProject do
  use Mix.Project

  @version "1.0.0"
  @source_url "https://github.com/hyperpolymath/feedback-o-tron"

  def project do
    [
      app: :feedback_a_tron,
      version: @version,
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      dialyzer: [
        plt_add_apps: [:mix, :ex_unit],
        ignore_warnings: ".dialyzer_ignore.exs"
      ],
      escript: escript(),
      releases: releases(),

      # Docs
      name: "FeedbackATron",
      description:
        "Feedback-o-Tron: multi-platform feedback and bug-report submission for people and AI agents",
      source_url: @source_url,
      docs: docs()
    ]
  end

  def application do
    [
      # :ssl required for NNTPS, SMTPS, DoT; :crypto for message IDs, DNS txn IDs
      # :public_key for TLS cert verification (cacerts_get/0)
      extra_applications: [:logger, :crypto, :ssl, :public_key, :inets],
      mod: {FeedbackATron.Application, []}
    ]
  end

  defp deps do
    [
      # MCP server framework
      {:elixir_mcp_server, "~> 0.1.0"},

      # HTTP client
      {:req, "~> 0.5"},

      # HTTP intake server (optional localhost bridge for the boj gateway/cartridge)
      {:bandit, "~> 1.5"},
      {:plug, "~> 1.16"},

      # JSON
      {:jason, "~> 1.4"},
      {:yaml_elixir, "~> 2.9"},

      # CLI argument parsing
      {:optimus, "~> 0.5"},

      # Terminal UI
      {:owl, "~> 0.11"},

      # Config file parsing
      {:toml, "~> 0.7"},

      # Fuzzy string matching for deduplication
      {:the_fuzz, "~> 0.6"},

      # For testing
      {:mox, "~> 1.0", only: :test},
      {:bypass, "~> 2.1", only: :test},

      # Docs
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},

      # Static analysis: `mix dialyzer` in CI. Without this dependency the
      # Dialyzer step failed with exit code 1 and continue-on-error hid it.
      {:dialyxir, "1.4.9", only: [:dev, :test], runtime: false}
    ]
  end

  defp escript do
    [main_module: FeedbackATron.CLI, name: "feedback-o-tron", app: nil]
  end

  defp releases do
    [
      feedback_a_tron: [
        steps: [:assemble, :tar]
      ]
    ]
  end

  defp docs do
    [
      main: "FeedbackATron.CLI",
      source_ref: "v#{@version}"
    ]
  end
end
