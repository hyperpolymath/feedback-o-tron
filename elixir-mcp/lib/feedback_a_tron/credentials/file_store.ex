# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Credentials.FileStore do
  @moduledoc """
  Reads credentials a person has written to plain-text files.

  Supports loading credentials from:
  - `~/.config/feedback-a-tron/credentials.toml`
  - `~/.netrc` (standard .netrc format for machine-token pairs)

  Neither is encrypted. Keep both at mode 0600; a file other accounts can read
  is still used, with a warning.

  This supplements the primary environment variable loading in Credentials.

  ## .netrc Format Support

  Standard .netrc entries are mapped to platform credentials:

      machine github.com
        login oauth
        password ghp_your_token_here

      machine gitlab.com
        login oauth
        password glpat-your_token_here

      machine bugzilla.redhat.com
        login user@example.com
        password api_key_here

  The one-line form, `machine github.com login oauth password ghp_...`, is read
  the same way. `default` entries are ignored: they name no platform.

  ## TOML Config Format

      [github]
      token = "ghp_your_token_here"

      [gitlab]
      token = "glpat-your_token_here"
      host = "gitlab.com"

      [bugzilla]
      api_key = "your_api_key"
      base_url = "https://bugzilla.redhat.com"

  Other platforms take the keys their channel module documents.
  """

  require Logger

  alias FeedbackATron.{Channel, StateDir}

  @netrc_path "~/.netrc"
  @config_path "~/.config/feedback-a-tron/credentials.toml"

  # Machine → platform atom mapping for .netrc
  @netrc_machine_map %{
    "github.com" => :github,
    "gitlab.com" => :gitlab,
    "bitbucket.org" => :bitbucket,
    "codeberg.org" => :codeberg,
    "bugzilla.redhat.com" => :bugzilla,
    "todo.sr.ht" => :sourcehut
  }

  @doc """
  Load credentials from .netrc file.

  Returns a map of `%{platform_atom => [%{source: :netrc, ...}]}`.
  """
  def load_netrc(path \\ @netrc_path) do
    path = Path.expand(path)

    case File.read(path) do
      {:ok, content} ->
        warn_if_exposed(path)
        parse_netrc(content)

      {:error, :enoent} ->
        %{}

      {:error, reason} ->
        Logger.debug("Could not read #{path}: #{inspect(reason)}")
        %{}
    end
  end

  @doc """
  Load credentials from TOML config file.

  Returns a map of `%{platform_atom => [%{source: :config_file, ...}]}`.
  """
  def load_toml_config(path \\ @config_path) do
    path = Path.expand(path)

    case File.read(path) do
      {:ok, content} ->
        warn_if_exposed(path)
        parse_toml_config(content, path)

      {:error, :enoent} ->
        %{}

      {:error, reason} ->
        Logger.debug("Could not read #{path}: #{inspect(reason)}")
        %{}
    end
  end

  @doc """
  Load credentials from all file-based sources.

  Returns a merged map of `%{platform_atom => [cred_map, ...]}`.
  """
  def load_all do
    netrc_creds = load_netrc()
    toml_creds = load_toml_config()

    Map.merge(netrc_creds, toml_creds, fn _key, v1, v2 -> v1 ++ v2 end)
  end

  defp warn_if_exposed(path) do
    if StateDir.exposed?(path) do
      Logger.warning("#{path} can be read by other accounts; run: chmod 600 #{path}")
    end
  end

  # --- .netrc parser ---

  # .netrc is a stream of whitespace-separated tokens; line breaks mean nothing
  # to it outside comments and macdef bodies.
  defp parse_netrc(content) do
    content
    |> String.replace(~r/^\s*macdef\b.*?(\n\s*\n|\z)/ms, "\n")
    |> String.split("\n")
    |> Enum.reject(&(&1 |> String.trim_leading() |> String.starts_with?("#")))
    |> Enum.flat_map(&String.split/1)
    |> netrc_entries([])
    |> Enum.reject(&is_nil(&1.password))
    |> Enum.reduce(%{}, fn entry, acc ->
      case Map.get(@netrc_machine_map, entry.machine) do
        nil ->
          acc

        platform ->
          cred = %{
            source: :netrc,
            token: entry.password,
            username: entry.login,
            machine: entry.machine
          }

          Map.update(acc, platform, [cred], &[cred | &1])
      end
    end)
  end

  # Newest entry first, so the reduce above leaves them in file order.
  defp netrc_entries(["machine", name | rest], entries),
    do: netrc_entries(rest, [%{machine: name, login: nil, password: nil} | entries])

  # "default" opens an entry too: without this its password would be read as
  # belonging to the machine before it.
  defp netrc_entries(["default" | rest], entries),
    do: netrc_entries(rest, [%{machine: nil, login: nil, password: nil} | entries])

  defp netrc_entries(["login", login | rest], [current | entries]),
    do: netrc_entries(rest, [%{current | login: login} | entries])

  defp netrc_entries(["password", password | rest], [current | entries]),
    do: netrc_entries(rest, [%{current | password: password} | entries])

  defp netrc_entries([_ | rest], entries), do: netrc_entries(rest, entries)
  defp netrc_entries([], entries), do: entries

  # --- TOML config parser ---

  defp parse_toml_config(content, path) do
    case Toml.decode(content) do
      {:ok, config} ->
        config
        |> Enum.reduce(%{}, fn {platform_str, values}, acc ->
          case Channel.platform_from_string(platform_str) do
            {:ok, platform} when is_map(values) ->
              cred =
                values
                |> Enum.flat_map(&known_cred_entry/1)
                |> Map.new()
                |> Map.put(:source, :config_file)
                |> bugzilla_token(platform)

              Map.put(acc, platform, [cred])

            _ ->
              acc
          end
        end)

      # Not the reason: a TOML syntax error quotes the text around it, and the
      # text in this file is credentials.
      {:error, _reason} ->
        Logger.warning("#{path} is not valid TOML; ignoring it")
        %{}
    end
  end

  # Credential keys accepted from TOML config. Whitelist map, never
  # String.to_atom/1 on file input (atom-table exhaustion, CWE-400).
  @known_cred_keys %{
    "token" => :token,
    "api_key" => :api_key,
    "host" => :host,
    "base_url" => :base_url,
    "username" => :username,
    "login" => :login,
    "password" => :password,
    "machine" => :machine,
    "access_token" => :access_token,
    "api_base" => :api_base,
    "api_token" => :api_token,
    "api_username" => :api_username,
    "api_version" => :api_version,
    "channel_id" => :channel_id,
    "client_id" => :client_id,
    "client_secret" => :client_secret,
    "default_category_id" => :default_category_id,
    "default_issue_type" => :default_issue_type,
    "email" => :email,
    "from" => :from,
    "homeserver" => :homeserver,
    "hyperkitty_url" => :hyperkitty_url,
    "list_address" => :list_address,
    "list_id" => :list_id,
    "newsgroup" => :newsgroup,
    "port" => :port,
    "project_key" => :project_key,
    "room_id" => :room_id,
    "server" => :server,
    "smtp_password" => :smtp_password,
    "smtp_port" => :smtp_port,
    "smtp_server" => :smtp_server,
    "smtp_username" => :smtp_username,
    "tracker" => :tracker,
    "webhook_url" => :webhook_url
  }

  defp known_cred_entry({key, value}) do
    case Map.fetch(@known_cred_keys, key) do
      {:ok, atom_key} -> [{atom_key, value}]
      :error -> []
    end
  end

  # Bugzilla calls it an API key; the channel sends it as its token.
  defp bugzilla_token(%{api_key: key} = cred, :bugzilla), do: Map.put_new(cred, :token, key)
  defp bugzilla_token(cred, _platform), do: cred
end
