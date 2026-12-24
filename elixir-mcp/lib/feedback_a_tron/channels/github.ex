# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channels.GitHub do
  @moduledoc """
  GitHub Issues channel — HTTPS only.
  Wraps existing Submitter.do_submit(:github, ...) logic via Channel behaviour.
  """

  @behaviour FeedbackATron.Channel

  alias FeedbackATron.Channels.CommandLine

  @impl true
  def platform, do: :github

  @impl true
  def transport, do: :https

  @impl true
  def validate_creds(cred) do
    if cred[:token], do: :ok, else: {:error, "GitHub token required"}
  end

  @impl true
  def submit(issue, cred, opts) do
    repo = issue.repo || opts[:repo]
    labels = Keyword.get(opts, :labels, [])
    label_args = Enum.flat_map(labels, &["--label", &1])

    args =
      ["issue", "create", "--repo", repo, "--title", issue.title, "--body", issue.body] ++
        label_args

    CommandLine.create_issue(:github, "gh", args, [{"GH_TOKEN", cred.token}])
  end
end
