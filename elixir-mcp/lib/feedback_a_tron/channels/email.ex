# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channels.Email do
  @moduledoc """
  Email channel — not built yet.

  Reserved for direct email to platforms without APIs, over SMTPS. The engine
  refuses it before it drafts, previews or sends anything (see
  `c:FeedbackATron.Channel.not_built/0`). The Mailman channel sends mail.
  """

  @behaviour FeedbackATron.Channel

  @impl true
  def not_built, do: "Use mailman, which sends mail to an address you configure."

  @impl true
  def platform, do: :email

  @impl true
  def transport, do: :smtps

  @impl true
  def validate_creds(cred) do
    cond do
      is_nil(cred[:smtp_server]) -> {:error, "SMTP server required"}
      is_nil(cred[:from_address]) -> {:error, "From address required"}
      true -> :ok
    end
  end

  @impl true
  def submit(_issue, _cred, _opts) do
    {:error,
     %{platform: :email, error: :not_implemented, reason: "Use Mailman channel for SMTPS"}}
  end
end
