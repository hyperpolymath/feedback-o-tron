# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Credentials do
  @moduledoc """
  Credential management with rotation support.

  Credentials are loaded from:
  1. Environment variables (GITHUB_TOKEN, GITLAB_TOKEN, etc.)
  2. CLI configs (~/.config/gh/hosts.yml, ~/.config/glab-cli/config.yml),
     and `gh auth token`, which also answers for the system keyring
  3. Plain-text files (~/.netrc, ~/.config/feedback-a-tron/credentials.toml);
     see `FeedbackATron.Credentials.FileStore`

  Nothing here is encrypted by this engine. Supports multiple credentials per
  platform for rotation. The struct never prints its contents.
  """

  require Logger

  @derive {Inspect, only: []}
  defstruct [
    :github,
    :gitlab,
    :bitbucket,
    :codeberg,
    :bugzilla,
    :email,
    :nntp,
    :discourse,
    :mailman,
    :sourcehut,
    :jira,
    :matrix,
    :discord,
    :reddit
  ]

  alias FeedbackATron.Credentials.FileStore

  @doc """
  Load credentials from all available sources.

  Priority (highest first):
  1. Environment variables
  2. CLI configs (~/.config/gh/hosts.yml, etc.)
  3. File-based stores (~/.netrc, ~/.config/feedback-a-tron/credentials.toml)
  """
  def load do
    env_creds = %__MODULE__{
      github: load_github_creds(),
      gitlab: load_gitlab_creds(),
      bitbucket: load_bitbucket_creds(),
      codeberg: load_codeberg_creds(),
      bugzilla: load_bugzilla_creds(),
      email: load_email_config(),
      nntp: load_nntp_creds(),
      discourse: load_discourse_creds(),
      mailman: load_mailman_creds(),
      sourcehut: load_sourcehut_creds(),
      jira: load_jira_creds(),
      matrix: load_matrix_creds(),
      discord: load_discord_creds(),
      reddit: load_reddit_creds()
    }

    # Merge file-based credentials (lower priority — appended after env/CLI creds).
    file_creds = FileStore.load_all()
    merge_file_credentials(env_creds, file_creds)
  end

  defp merge_file_credentials(creds, file_creds) do
    Enum.reduce(file_creds, creds, fn {platform, file_entries}, acc ->
      current = Map.get(acc, platform)

      merged =
        cond do
          is_list(current) -> current ++ file_entries
          is_nil(current) -> file_entries
          true -> [current | file_entries]
        end

      Map.put(acc, platform, merged)
    end)
  end

  @doc """
  Get the best available credential for a platform.
  Implements rotation to distribute API load.
  """
  def get(creds, platform) do
    case Map.get(creds, platform) do
      nil -> {:error, :no_credentials}
      [] -> {:error, :no_credentials}
      [cred] -> {:ok, cred}
      creds when is_list(creds) -> {:ok, rotate(platform, creds)}
    end
  end

  # GitHub: Check env, then gh CLI config
  defp load_github_creds do
    creds = []

    # Environment variable
    creds =
      case System.get_env("GITHUB_TOKEN") || System.get_env("GH_TOKEN") do
        nil -> creds
        token -> [%{source: :env, token: token} | creds]
      end

    # gh CLI config
    creds =
      case load_gh_cli_token() do
        nil -> creds
        token -> [%{source: :gh_cli, token: token} | creds]
      end

    creds
  end

  defp load_gh_cli_token do
    load_gh_hosts_token() || load_gh_auth_token()
  end

  # gh writes oauth_token into hosts.yml only when no system keyring is
  # available; on a desktop the token lives in the keyring and hosts.yml has
  # no oauth_token line. `gh auth token` answers in both cases.
  defp load_gh_hosts_token do
    config_path = Path.expand("~/.config/gh/hosts.yml")

    case File.read(config_path) do
      {:ok, content} ->
        case YamlElixir.read_from_string(content) do
          {:ok, %{"github.com" => %{"oauth_token" => token}}} -> token
          _ -> nil
        end

      {:error, _} ->
        nil
    end
  end

  defp load_gh_auth_token, do: gh_auth_token(&System.cmd/3)

  @doc false
  def gh_auth_token(cmd) do
    case cmd.("gh", ["auth", "token"], stderr_to_stdout: true) do
      {out, 0} ->
        case String.trim(out) do
          "" -> nil
          token -> token
        end

      _ ->
        nil
    end
  rescue
    # System.cmd raises ErlangError :enoent when gh is not installed.
    ErlangError -> nil
  end

  # GitLab: Check env, then glab CLI config
  defp load_gitlab_creds do
    creds = []

    creds =
      case System.get_env("GITLAB_TOKEN") do
        nil -> creds
        token -> [%{source: :env, token: token, host: "gitlab.com"} | creds]
      end

    creds =
      case load_glab_cli_token() do
        nil -> creds
        {token, host} -> [%{source: :glab_cli, token: token, host: host} | creds]
      end

    creds
  end

  defp load_glab_cli_token do
    config_path = Path.expand("~/.config/glab-cli/config.yml")

    case File.read(config_path) do
      {:ok, content} ->
        case YamlElixir.read_from_string(content) do
          {:ok, %{"hosts" => %{"gitlab.com" => %{"token" => token}}}} ->
            {token, "gitlab.com"}

          _ ->
            nil
        end

      {:error, _} ->
        nil
    end
  end

  # Bitbucket: App password from env or config
  defp load_bitbucket_creds do
    case System.get_env("BITBUCKET_TOKEN") do
      nil ->
        []

      token ->
        username = System.get_env("BITBUCKET_USERNAME", "hyperpolymath")
        [%{source: :env, token: token, username: username}]
    end
  end

  # Codeberg: Token from env
  defp load_codeberg_creds do
    case System.get_env("CODEBERG_TOKEN") do
      nil -> []
      token -> [%{source: :env, token: token}]
    end
  end

  # Bugzilla: API key from env
  defp load_bugzilla_creds do
    creds = []

    creds =
      case System.get_env("BUGZILLA_API_KEY") do
        nil ->
          creds

        token ->
          [
            %{
              source: :env,
              token: token,
              base_url: System.get_env("BUGZILLA_URL", "https://bugzilla.redhat.com")
            }
            | creds
          ]
      end

    # Also support username/password auth
    creds =
      case {System.get_env("BUGZILLA_USERNAME"), System.get_env("BUGZILLA_PASSWORD")} do
        {nil, _} ->
          creds

        {_, nil} ->
          creds

        {user, pass} ->
          [
            %{
              source: :env,
              username: user,
              password: pass,
              base_url: System.get_env("BUGZILLA_URL", "https://bugzilla.redhat.com")
            }
            | creds
          ]
      end

    creds
  end

  # Email: SMTP config
  defp load_email_config do
    case System.get_env("SMTP_HOST") do
      nil ->
        []

      host ->
        [
          %{
            source: :env,
            smtp_server: host,
            port: String.to_integer(System.get_env("SMTP_PORT", "465")),
            username: System.get_env("SMTP_USERNAME"),
            password: System.get_env("SMTP_PASSWORD"),
            from_address: System.get_env("SMTP_FROM", "feedback@localhost"),
            default_recipient: System.get_env("FEEDBACK_EMAIL_TO")
          }
        ]
    end
  end

  # NNTP: NNTPS server config
  defp load_nntp_creds do
    case System.get_env("NNTP_SERVER") do
      nil ->
        []

      server ->
        [
          %{
            source: :env,
            server: server,
            port: String.to_integer(System.get_env("NNTP_PORT", "563")),
            newsgroup: System.get_env("NNTP_NEWSGROUP"),
            username: System.get_env("NNTP_USERNAME"),
            password: System.get_env("NNTP_PASSWORD"),
            from: System.get_env("NNTP_FROM", "feedback-a-tron@localhost")
          }
        ]
    end
  end

  # Discourse: HTTPS API
  defp load_discourse_creds do
    case System.get_env("DISCOURSE_URL") do
      nil ->
        []

      url ->
        if String.starts_with?(url, "https://") do
          [
            %{
              source: :env,
              base_url: url,
              api_key: System.get_env("DISCOURSE_API_KEY"),
              api_username: System.get_env("DISCOURSE_API_USERNAME", "system"),
              default_category_id: System.get_env("DISCOURSE_CATEGORY_ID")
            }
          ]
        else
          Logger.warning("DISCOURSE_URL ignored: it must start with https://")
          []
        end
    end
  end

  # Mailman: SMTPS or HyperKitty REST
  defp load_mailman_creds do
    creds = []

    # HyperKitty REST API
    creds =
      case System.get_env("HYPERKITTY_URL") do
        nil ->
          creds

        url ->
          if String.starts_with?(url, "https://") do
            [
              %{
                source: :env,
                hyperkitty_url: url,
                api_key: System.get_env("HYPERKITTY_API_KEY"),
                list_id: System.get_env("MAILMAN_LIST_ID")
              }
              | creds
            ]
          else
            creds
          end
      end

    # Direct SMTPS to list address
    creds =
      case System.get_env("MAILMAN_LIST_ADDRESS") do
        nil ->
          creds

        list_addr ->
          [
            %{
              source: :env,
              list_address: list_addr,
              smtp_server: System.get_env("MAILMAN_SMTP_SERVER"),
              smtp_port: String.to_integer(System.get_env("MAILMAN_SMTP_PORT", "465")),
              smtp_username: System.get_env("MAILMAN_SMTP_USERNAME"),
              smtp_password: System.get_env("MAILMAN_SMTP_PASSWORD"),
              from: System.get_env("MAILMAN_FROM", "feedback-a-tron@localhost")
            }
            | creds
          ]
      end

    creds
  end

  # SourceHut: personal access token
  defp load_sourcehut_creds do
    case System.get_env("SRHT_TOKEN") do
      nil ->
        []

      token ->
        [
          %{
            source: :env,
            token: token,
            tracker: System.get_env("SRHT_TRACKER"),
            api_base: System.get_env("SRHT_API_BASE", "https://todo.sr.ht")
          }
        ]
    end
  end

  # Jira: Cloud (email + API token) or Server (PAT)
  defp load_jira_creds do
    case System.get_env("JIRA_URL") do
      nil ->
        []

      url ->
        if String.starts_with?(url, "https://") do
          [
            %{
              source: :env,
              base_url: url,
              email: System.get_env("JIRA_EMAIL"),
              api_token: System.get_env("JIRA_API_TOKEN"),
              token: System.get_env("JIRA_TOKEN"),
              project_key: System.get_env("JIRA_PROJECT_KEY"),
              default_issue_type: System.get_env("JIRA_ISSUE_TYPE", "Task"),
              api_version: System.get_env("JIRA_API_VERSION", "2")
            }
          ]
        else
          Logger.warning("JIRA_URL ignored: it must start with https://")
          []
        end
    end
  end

  # Matrix: homeserver + access token
  defp load_matrix_creds do
    case System.get_env("MATRIX_HOMESERVER") do
      nil ->
        []

      homeserver ->
        if String.starts_with?(homeserver, "https://") do
          [
            %{
              source: :env,
              homeserver: homeserver,
              access_token: System.get_env("MATRIX_ACCESS_TOKEN"),
              room_id: System.get_env("MATRIX_ROOM_ID")
            }
          ]
        else
          Logger.warning("MATRIX_HOMESERVER ignored: it must start with https://")
          []
        end
    end
  end

  # Discord: Bot token + channel, or webhook URL
  defp load_discord_creds do
    creds = []

    # Bot mode: token + channel_id
    creds =
      case System.get_env("DISCORD_BOT_TOKEN") do
        nil ->
          creds

        token ->
          channel_id = System.get_env("DISCORD_CHANNEL_ID")

          if channel_id do
            [%{source: :env, token: "Bot #{token}", channel_id: channel_id} | creds]
          else
            Logger.warning(
              "DISCORD_BOT_TOKEN set but DISCORD_CHANNEL_ID missing, skipping bot mode"
            )

            creds
          end
      end

    # Webhook mode: standalone webhook URL
    creds =
      case System.get_env("DISCORD_WEBHOOK_URL") do
        nil ->
          creds

        url ->
          if String.starts_with?(url, "https://discord.com/api/webhooks/") do
            [%{source: :env, webhook_url: url} | creds]
          else
            # Never the value: a webhook URL is itself the secret.
            Logger.warning(
              "DISCORD_WEBHOOK_URL ignored: it must start with https://discord.com/api/webhooks/"
            )

            creds
          end
      end

    creds
  end

  # Reddit: OAuth2 script app credentials
  defp load_reddit_creds do
    case {System.get_env("REDDIT_CLIENT_ID"), System.get_env("REDDIT_CLIENT_SECRET")} do
      {nil, _} ->
        []

      {_, nil} ->
        []

      {client_id, client_secret} ->
        username = System.get_env("REDDIT_USERNAME")
        password = System.get_env("REDDIT_PASSWORD")

        if username && password do
          [
            %{
              source: :env,
              client_id: client_id,
              client_secret: client_secret,
              username: username,
              password: password
            }
          ]
        else
          Logger.warning("REDDIT_CLIENT_ID/SECRET set but REDDIT_USERNAME/PASSWORD missing")
          []
        end
    end
  end

  # Round-robin per platform, held in the calling process. One shared index
  # for all platforms walked off the end of the shorter lists and returned nil.
  defp rotate(platform, creds) do
    key = {:credential_rotation_index, platform}
    index = Process.get(key, 0)
    Process.put(key, index + 1)
    Enum.at(creds, rem(index, length(creds)))
  end
end
