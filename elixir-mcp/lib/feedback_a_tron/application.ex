# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Application do
  @moduledoc """
  OTP Application for FeedbackATron.

  Supervises:
  - Consent: Mints and spends the one-time consent capabilities the send
    path requires (see `FeedbackATron.Consent`)
  - Submitter: Multi-platform issue submission
  - Deduplicator: Prevents duplicate submissions
  - AuditLog: Records all operations
  - Synthesis.TemplateCache: TTL cache for fetched issue-form templates
  - NetworkVerifier: Pre-flight network checks
  - Doors: MCP stdio server and HTTP intake, opened by `FeedbackATron.Doors`
    from the `:doors` application env or the `FEEDBACK_O_TRON_*` environment
  """

  use Application

  @impl true
  def start(_type, _args) do
    doors =
      FeedbackATron.Doors.config(
        Application.get_env(:feedback_a_tron, :doors, []),
        System.get_env()
      )

    opts = [strategy: :one_for_one, name: FeedbackATron.Supervisor]

    case FeedbackATron.Doors.start_supervisor(doors, core_children(), opts) do
      {:ok, pid, _port_used} -> {:ok, pid}
      {:error, reason} -> {:error, reason}
    end
  end

  defp core_children do
    [
      FeedbackATron.Consent,
      FeedbackATron.RateLimiter,
      FeedbackATron.Submitter,
      FeedbackATron.Deduplicator,
      FeedbackATron.AuditLog,
      FeedbackATron.Synthesis.TemplateCache,
      # Network verification (optional, can be disabled)
      {FeedbackATron.NetworkVerifier, enabled: true}
    ]
  end
end
