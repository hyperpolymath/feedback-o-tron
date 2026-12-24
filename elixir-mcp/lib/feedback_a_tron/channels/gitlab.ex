# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channels.GitLab do
  @moduledoc """
  GitLab Issues channel — HTTPS only.
  Wraps existing Submitter.do_submit(:gitlab, ...) logic via Channel behaviour.
  """

  @behaviour FeedbackATron.Channel

  alias FeedbackATron.Channels.CommandLine

  @impl true
  def platform, do: :gitlab

  @impl true
  def transport, do: :https

  @impl true
  def validate_creds(cred) do
    if cred[:token], do: :ok, else: {:error, "GitLab token required"}
  end

  @impl true
  def submit(issue, cred, opts) do
    repo = issue.repo || opts[:repo]

    label_args =
      case Keyword.get(opts, :labels, []) do
        [] -> []
        labels -> ["--label", Enum.join(labels, ",")]
      end

    args =
      ["issue", "create", "--repo", repo, "--title", issue.title, "--description", issue.body] ++
        label_args

    CommandLine.create_issue(:gitlab, "glab", args, [{"GITLAB_TOKEN", cred.token}])
  end
end
