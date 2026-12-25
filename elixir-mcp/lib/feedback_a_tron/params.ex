# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Params do
  @moduledoc """
  Shared request-parameter parsing for the intake surfaces.

  Both the MCP tools (`FeedbackATron.MCP.Tools.*`) and the HTTP intake
  router (`FeedbackATron.HTTPIntake.Router`) accept the same wire
  arguments; this module keeps their interpretation identical so a
  cartridge can forward arguments to either surface unchanged.
  """

  @doc "A platform's error as text for a wire answer."
  def error_text(error) when is_binary(error), do: error
  def error_text(error), do: inspect(error)

  # SP1b pre-ledger rule: neither door ever sends. Consent is a person typing y
  # at a terminal after reading the whole payload; it cannot be asserted over
  # the wire, so every report filed through a door comes back drafted.
  @doc "What a door answers for a drafted report."
  @spec drafted(map()) :: map()
  def drafted(%{platform: platform, would_submit: issue, draft: draft}) do
    answer = %{
      platform: platform,
      status: "drafted_needs_human_consent",
      title: issue.title
    }

    case draft do
      {:kept, id} ->
        Map.merge(answer, %{
          draft_id: id,
          detail:
            "This door never sends. The report was checked for duplicates and kept as draft #{id}. " <>
              "Filing it requires a person: run `feedback-o-tron review #{id}` at a terminal, " <>
              "read the whole report, and type y."
        })

      {:not_kept, reason} ->
        Map.put(
          answer,
          :detail,
          "This door never sends. The report was drafted and checked for duplicates, but not kept (#{reason}). " <>
            "Filing it requires a person: run `feedback-o-tron submit ...` at a terminal, " <>
            "read the whole payload, and type y."
        )
    end
  end

  @doc """
  Parse a list of platform name strings into platform atoms.

  Unknown platform names are dropped. `nil`, non-lists, and lists that
  contain no known platforms all fall back to `[:github]`.
  """
  def parse_platforms(nil), do: [:github]

  def parse_platforms(platforms) when is_list(platforms) do
    platforms
    |> Enum.map(&platform_atom/1)
    |> Enum.filter(& &1)
    |> case do
      [] -> [:github]
      list -> list
    end
  end

  def parse_platforms(_), do: [:github]

  # Every registered name, not a list kept here: a platform missing from that
  # list came back as a draft for GitHub.
  defp platform_atom(name) do
    case FeedbackATron.Channel.platform_from_string(name) do
      {:ok, platform} -> platform
      :error -> nil
    end
  end
end
