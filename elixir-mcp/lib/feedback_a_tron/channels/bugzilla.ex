# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channels.Bugzilla do
  @moduledoc """
  Bugzilla channel — HTTPS only (REST API v1).
  """

  @behaviour FeedbackATron.Channel

  @default_url "https://bugzilla.redhat.com"

  @impl true
  def platform, do: :bugzilla

  @impl true
  def transport, do: :https

  @impl true
  def validate_creds(cred) do
    cond do
      not String.starts_with?(cred[:base_url] || @default_url, "https://") ->
        {:error, "Bugzilla URL must be HTTPS"}

      cred[:token] ->
        :ok

      red_hat?(cred[:base_url] || @default_url) ->
        {:error, "bugzilla.redhat.com accepts only an API key (BUGZILLA_API_KEY)"}

      cred[:username] && cred[:password] ->
        :ok

      true ->
        {:error, "Bugzilla API key or username/password required"}
    end
  end

  @impl true
  def fixed_fields(opts) do
    opts |> report_fields() |> Enum.sort() |> Enum.map(fn {k, v} -> {to_string(k), v} end)
  end

  # Bugzilla refuses a report without these. They are defaults, not facts about
  # the person's machine, which is why the consent preview shows them.
  defp report_fields(opts) do
    %{
      component: opts[:component] || "distribution",
      version: opts[:version] || "rawhide",
      op_sys: "Linux",
      platform: "x86_64",
      severity: opts[:severity] || "medium"
    }
  end

  @impl true
  def destination(cred), do: FeedbackATron.Channel.location(cred[:base_url] || @default_url)

  @impl true
  def submit(issue, cred, opts) do
    base_url = cred[:base_url] || @default_url

    {headers, login} = authenticate(cred, base_url)

    body =
      opts
      |> report_fields()
      |> Map.merge(%{product: issue.repo, summary: issue.title, description: issue.body})
      |> Map.merge(login)

    url = "#{base_url}/rest/bug"

    case Req.post(url, json: body, headers: headers) do
      # Bugzilla 5 answers a create with 201; some installations with 200.
      {:ok, %{status: status, body: %{"id" => bug_id}}} when status in [200, 201] ->
        {:ok,
         %{platform: :bugzilla, url: "#{base_url}/show_bug.cgi?id=#{bug_id}", bug_id: bug_id}}

      {:ok, %{status: 401, body: _error}} ->
        {:error,
         %FeedbackATron.Error.AuthenticationError{platform: :bugzilla, reason: "API key rejected"}}

      {:ok, %{status: 429, body: _error}} ->
        {:error,
         %FeedbackATron.Error.RateLimitError{platform: :bugzilla, resets_at: nil, remaining: 0}}

      {:ok, %{status: status, body: error}} when status >= 400 and status < 500 ->
        {:error, %FeedbackATron.Error.ValidationError{field: "bug", reason: inspect(error)}}

      {:ok, %{status: status, body: error}} ->
        {:error,
         %FeedbackATron.Error.PlatformError{
           platform: :bugzilla,
           status: status,
           body: inspect(error)
         }}

      {:error, reason} ->
        {:error,
         %FeedbackATron.Error.NetworkError{platform: :bugzilla, reason: inspect(reason), url: url}}
    end
  end

  # Red Hat's Bugzilla takes the API key as a Bearer token and rejects it
  # anywhere else. Upstream Bugzilla 5 does not read that header; it takes the
  # credentials as fields of the JSON request (WebService/Util.pm,
  # fix_credentials). Never in the query string, where proxies log them.
  defp authenticate(cred, base_url) do
    if red_hat?(base_url) do
      {[{"Authorization", "Bearer #{cred[:token]}"}], %{}}
    else
      {[], login_fields(cred)}
    end
  end

  defp login_fields(%{token: token}) when is_binary(token), do: %{Bugzilla_api_key: token}

  defp login_fields(cred),
    do: %{Bugzilla_login: cred.username, Bugzilla_password: cred.password}

  defp red_hat?(url), do: URI.parse(url).host == "bugzilla.redhat.com"
end
