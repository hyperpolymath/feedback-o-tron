# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channels.CommandLine do
  @moduledoc """
  Runs `gh` and `glab` for the GitHub and GitLab channels.

  Both print errors on stderr, which `System.cmd/3` does not return by
  default: every failure used to arrive as an empty string, so a rejected
  login was indistinguishable from anything else. Both also have to be
  installed, and `System.cmd/3` raises when they are not.
  """

  alias FeedbackATron.Error.{AuthenticationError, PlatformError, RateLimitError, ValidationError}

  @doc "Run `command` and return the URL of the issue it created."
  @spec create_issue(atom(), String.t(), [String.t()], [{String.t(), String.t()}]) ::
          {:ok, %{platform: atom(), url: String.t()}} | {:error, map()}
  def create_issue(platform, command, args, env) do
    case System.find_executable(command) do
      nil ->
        {:error,
         %{
           platform: platform,
           error:
             "#{command} is not installed or not on PATH; it is needed to file on #{platform}"
         }}

      path ->
        case System.cmd(path, args, env: env, stderr_to_stdout: true) do
          {output, 0} -> {:ok, %{platform: platform, url: issue_url(output)}}
          {output, _code} -> {:error, classify(platform, String.trim(output))}
        end
    end
  end

  # Progress lines share the stream with the URL.
  defp issue_url(output) do
    case Regex.run(~r{https://\S+/issues/\d+}, output) do
      [url] -> url
      nil -> String.trim(output)
    end
  end

  defp classify(platform, output) do
    cond do
      output =~ ~r/\b401\b|bad credentials|unauthorized|auth login|authentication/i ->
        %AuthenticationError{platform: platform, reason: "token rejected: #{output}"}

      output =~ ~r/\b429\b|rate limit/i ->
        %RateLimitError{platform: platform, resets_at: nil, remaining: 0}

      output =~ ~r/\b422\b|validation/i ->
        %ValidationError{field: "issue", reason: output}

      true ->
        %PlatformError{platform: platform, status: nil, body: output}
    end
  end
end
