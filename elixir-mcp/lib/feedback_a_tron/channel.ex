# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channel do
  @moduledoc """
  Behaviour for feedback submission channels.

  Every channel must implement:
  - `platform/0` — atom identifying the platform
  - `submit/3` — submit an issue given credentials and options
  - `validate_creds/1` — check that credentials are usable
  - `transport/0` — the secure transport type (:https, :nntps, :smtps, :matrix)

  All channels MUST use encrypted transport. No plaintext ever.
  DNS resolution uses DoH/DoT/DoQ exclusively (see SecureDNS).
  """

  @type issue :: %{
          title: String.t(),
          body: String.t(),
          repo: String.t() | nil
        }

  @type cred :: map()
  @type opts :: keyword()
  # Channels return extra keys beside the contract keys (e.g. Bugzilla
  # bug_id, Email reason) and error structs carrying a platform field,
  # so the map types allow additional atom keys.
  @type submit_result ::
          {:ok,
           %{
             required(:platform) => atom(),
             required(:url) => String.t(),
             optional(atom()) => term()
           }}
          | {:error,
             %{
               required(:platform) => atom(),
               optional(atom()) => term()
             }}

  @doc "Atom identifying this channel (e.g. :nntp, :discourse, :matrix)."
  @callback platform() :: atom()

  @doc "Secure transport type — must be encrypted."
  @callback transport() :: :https | :nntps | :smtps | :matrix

  @doc "Submit an issue/report to this channel."
  @callback submit(issue(), cred(), opts()) :: submit_result()

  @doc "Validate that credentials are sufficient for submission."
  @callback validate_creds(cred()) :: :ok | {:error, String.t()}

  @doc """
  What this channel adds to every report besides the title and body, as
  `{name, value}` pairs, so the consent preview can show it.
  """
  @callback fixed_fields(opts()) :: [{String.t(), String.t()}]

  @doc """
  Where on the platform this credential sends to, when the report's `repo`
  does not say: the server, room, list or project. Used to tell two
  destinations apart in the submission history, so it must hold no secret.
  """
  @callback destination(cred()) :: String.t()

  @doc """
  What to use instead, from a channel that cannot send yet. A channel that can
  send does not define this.
  """
  @callback not_built() :: String.t()
  @optional_callbacks fixed_fields: 1, destination: 1, not_built: 0

  @doc """
  `:ok`, or `{:error, reason}` for a platform that is registered but not built.

  Asked before anything else, dry runs and drafts included: neither may
  suggest that a report could be sent this way.
  """
  @spec built(atom()) :: :ok | {:error, %{platform: atom(), error: String.t()}}
  def built(platform) do
    with {:ok, mod} <- get(platform),
         true <- Code.ensure_loaded?(mod) and function_exported?(mod, :not_built, 0) do
      {:error, %{platform: platform, error: "not built yet. #{mod.not_built()}"}}
    else
      _ -> :ok
    end
  end

  @doc "The `c:destination/1` of `platform` for `cred`, or `nil` where the repo says it all."
  @spec destination(atom(), cred()) :: String.t() | nil
  def destination(platform, cred) do
    with {:ok, mod} <- get(platform),
         true <- Code.ensure_loaded?(mod) and function_exported?(mod, :destination, 1) do
      mod.destination(cred)
    else
      _ -> nil
    end
  end

  @doc "Host, port and path of a URL: never user information or a query."
  @spec location(String.t()) :: String.t()
  def location(url) do
    uri = URI.parse(url)
    port = if uri.port in [nil, 443], do: "", else: ":#{uri.port}"
    # Host names ignore case; paths do not.
    String.trim_trailing("#{String.downcase(uri.host || "")}#{port}#{uri.path}", "/")
  end

  @doc "The `c:fixed_fields/1` of `platform`, or `[]`."
  @spec fixed_fields(atom(), opts()) :: [{String.t(), String.t()}]
  def fixed_fields(platform, opts) do
    with {:ok, mod} <- get(platform),
         true <- Code.ensure_loaded?(mod) and function_exported?(mod, :fixed_fields, 1) do
      mod.fixed_fields(opts)
    else
      _ -> []
    end
  end

  @doc """
  Returns all registered channel modules, keyed by platform atom.
  """
  def registry do
    %{
      # Original channels (legacy dispatch, will be migrated)
      github: FeedbackATron.Channels.GitHub,
      gitlab: FeedbackATron.Channels.GitLab,
      bitbucket: FeedbackATron.Channels.Bitbucket,
      codeberg: FeedbackATron.Channels.Codeberg,
      bugzilla: FeedbackATron.Channels.Bugzilla,
      email: FeedbackATron.Channels.Email,
      # New secure channels
      nntp: FeedbackATron.Channels.NNTP,
      discourse: FeedbackATron.Channels.Discourse,
      mailman: FeedbackATron.Channels.Mailman,
      sourcehut: FeedbackATron.Channels.SourceHut,
      jira: FeedbackATron.Channels.Jira,
      matrix: FeedbackATron.Channels.Matrix,
      discord: FeedbackATron.Channels.Discord,
      reddit: FeedbackATron.Channels.Reddit
    }
  end

  @doc """
  The platform atom for a name typed by a person or read from a file.

  `String.to_existing_atom/1` is not enough here: atoms exist only once a
  module that mentions them is loaded, and in the built binary modules load on
  first use, so every platform except the default was "not an existing atom".
  """
  @spec platform_from_string(term()) :: {:ok, atom()} | :error
  def platform_from_string(name) do
    case Enum.find(Map.keys(registry()), &(Atom.to_string(&1) == name)) do
      nil -> :error
      platform -> {:ok, platform}
    end
  end

  @doc "Look up a channel module by platform atom."
  def get(platform) do
    case Map.get(registry(), platform) do
      nil -> {:error, :unknown_platform}
      mod -> {:ok, mod}
    end
  end
end
