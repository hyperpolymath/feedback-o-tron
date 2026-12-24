# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# What this engine writes to disk and to its log, and who can read it.
defmodule FeedbackATron.PrivateDataTest do
  use ExUnit.Case, async: false

  import Bitwise
  import ExUnit.CaptureLog

  alias FeedbackATron.{AuditLog, Channel, Credentials, StateDir, Submitter}
  alias FeedbackATron.Credentials.FileStore

  setup do
    dir = Path.join(System.tmp_dir!(), "fot-private-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir}
  end

  defp mode(path), do: File.stat!(path).mode &&& 0o777

  defp with_env(vars, fun) do
    before = Map.new(vars, fn {name, _} -> {name, System.get_env(name)} end)
    System.put_env(vars)

    try do
      fun.()
    after
      System.put_env(before)
    end
  end

  describe "StateDir" do
    test "creates the directory owner-only", %{dir: dir} do
      path = Path.join(dir, "new")
      assert StateDir.ensure!(path) == path
      assert mode(path) == 0o700
    end

    test "never re-permissions a shared directory; it makes a private one inside", %{dir: dir} do
      File.chmod!(dir, 0o755)
      private = StateDir.ensure!(dir)
      assert private == Path.join(dir, "feedback-a-tron")
      assert mode(private) == 0o700
      assert mode(dir) == 0o755
    end

    test "tightens its own directory if it was left open", %{dir: dir} do
      path = Path.join(dir, "feedback-a-tron")
      File.mkdir!(path)
      File.chmod!(path, 0o755)
      assert StateDir.ensure!(path) == path
      assert mode(path) == 0o700
    end

    test "an unusable directory falls back to a private one, and says so", %{dir: dir} do
      file = Path.join(dir, "a-file")
      File.write!(file, "")

      {fallback, log} = with_log(fn -> StateDir.ensure!(Path.join(file, "sub")) end)
      on_exit(fn -> File.rm_rf!(fallback) end)

      assert mode(fallback) == 0o700
      assert log =~ "cannot use state directory"
    end

    test "the temp directory is not where state goes by default" do
      saved = Application.fetch_env!(:feedback_a_tron, :state_dir)
      Application.delete_env(:feedback_a_tron, :state_dir)
      on_exit(fn -> Application.put_env(:feedback_a_tron, :state_dir, saved) end)

      with_env(%{"XDG_STATE_HOME" => "/x/state", "FEEDBACK_O_TRON_STATE_DIR" => ""}, fn ->
        assert StateDir.configured() == "/x/state/feedback-a-tron"
      end)
    end
  end

  describe "the audit log" do
    test "is readable by its owner only" do
      assert mode(AuditLog.stats().log_file) == 0o600
    end

    test "holds the digest of a report, never its body" do
      body = "my home address is in this body #{System.unique_integer([:positive])}"
      issue = %{title: "audit body check", body: body, repo: "o/r"}

      {:ok, id, [{:ok, %{status: :drafted_needs_human_consent}}]} =
        Submitter.submit(issue, dedupe: false)

      # Submitter flushes before it answers, so the entry is already on disk.
      log = File.read!(AuditLog.stats().log_file)
      refute log =~ body

      entry = log |> String.split("\n") |> Enum.find(&(&1 =~ id)) |> Jason.decode!()

      assert entry["data"]["issue"]["body_sha256"] ==
               Base.encode16(:crypto.hash(:sha256, body), case: :lower)
    end

    test "drops credential-like fields at any depth, whoever logs them" do
      marker = "s3cret-#{System.unique_integer([:positive])}"

      AuditLog.log(:config_change, %{
        kept: "visible",
        nested: [%{api_token: marker, deeper: %{"webhook_url" => marker}}]
      })

      AuditLog.flush()
      log = File.read!(AuditLog.stats().log_file)
      assert log =~ "visible"
      refute log =~ marker
    end
  end

  describe "credentials" do
    test "the struct does not print its contents" do
      refute inspect(%Credentials{github: [%{token: "tok-abc"}]}) =~ "tok-abc"
    end

    test "a rejected webhook URL is not logged: the URL is the secret" do
      log =
        capture_log(fn ->
          with_env(
            %{"DISCORD_WEBHOOK_URL" => "https://discordapp.com/api/webhooks/1/HOOKSECRET"},
            &Credentials.load/0
          )
        end)

      assert log =~ "DISCORD_WEBHOOK_URL ignored"
      refute log =~ "HOOKSECRET"
    end

    test "SMTP settings are a credential list like every other platform's" do
      with_env(%{"SMTP_HOST" => "mail.example.org", "SMTP_PASSWORD" => "hunter2"}, fn ->
        assert {:ok, %{smtp_server: "mail.example.org"} = cred} =
                 Credentials.get(Credentials.load(), :email)

        assert :ok = FeedbackATron.Channels.Email.validate_creds(cred)
      end)
    end

    test "rotation never yields nil when platforms have different numbers of credentials" do
      creds = %Credentials{
        github: [%{token: 1}, %{token: 2}, %{token: 3}],
        gitlab: [%{token: :a}, %{token: :b}]
      }

      picked =
        for platform <- [:github, :github, :gitlab, :gitlab, :gitlab, :github] do
          {:ok, %{token: token}} = Credentials.get(creds, platform)
          token
        end

      assert picked == [1, 2, :a, :b, :a, 3]
    end
  end

  describe "credential files" do
    defp write_private(dir, name, text) do
      path = Path.join(dir, name)
      File.write!(path, text)
      File.chmod!(path, 0o600)
      path
    end

    defp write_netrc(dir, text), do: write_private(dir, "netrc", text)
    defp write_toml(dir, text), do: write_private(dir, "credentials.toml", text)

    test "reads one-line and multi-line .netrc entries alike", %{dir: dir} do
      path =
        write_netrc(dir, """
        # comment with machine github.com password nope
        machine codeberg.org login me password cb-tok
        machine gitlab.com
          login oauth
          password gl-tok
        default login anonymous password not-a-platform-token
        """)

      assert %{codeberg: [%{token: "cb-tok"}], gitlab: [%{token: "gl-tok"}]} =
               creds = FileStore.load_netrc(path)

      assert map_size(creds) == 2
    end

    test "the documented Bugzilla example is accepted by the Bugzilla channel", %{dir: dir} do
      path =
        write_toml(dir, """
        [bugzilla]
        api_key = "your_api_key"
        base_url = "https://bugzilla.redhat.com"
        """)

      assert %{bugzilla: [cred]} = FileStore.load_toml_config(path)
      assert :ok = FeedbackATron.Channels.Bugzilla.validate_creds(cred)
    end

    test "every other platform can be configured from the file too", %{dir: dir} do
      path =
        write_toml(dir, """
        [matrix]
        homeserver = "https://matrix.example.org"
        access_token = "t"
        room_id = "!r:example.org"
        [discourse]
        base_url = "https://forum.example.org"
        api_key = "k"
        api_username = "u"
        [jira]
        base_url = "https://jira.example.org"
        token = "t"
        project_key = "P"
        [mailman]
        list_address = "list@example.org"
        smtp_server = "mail.example.org"
        [nntp]
        server = "news.example.org"
        newsgroup = "comp.test"
        [sourcehut]
        token = "t"
        tracker = "~u/t"
        [discord]
        webhook_url = "https://discord.com/api/webhooks/1/x"
        [reddit]
        client_id = "i"
        client_secret = "s"
        username = "u"
        password = "p"
        """)

      config = FileStore.load_toml_config(path)
      assert map_size(config) == 8

      for {platform, [cred]} <- config do
        {:ok, channel} = Channel.get(platform)
        assert {platform, :ok} == {platform, channel.validate_creds(cred)}
      end
    end

    test "a file other accounts can read is used, with a warning", %{dir: dir} do
      path = write_netrc(dir, "machine github.com login o password gh-tok\n")
      refute capture_log(fn -> FileStore.load_netrc(path) end) =~ "chmod 600"

      File.chmod!(path, 0o644)
      {creds, log} = with_log(fn -> FileStore.load_netrc(path) end)
      assert %{github: [%{token: "gh-tok"}]} = creds
      assert log =~ "chmod 600 #{path}"
      refute log =~ "gh-tok"
    end

    test "a TOML syntax error does not quote the file into the log", %{dir: dir} do
      path = write_toml(dir, "[github]\ntoken = \"tok-in-broken-file\nx = 1\n")
      {creds, log} = with_log(fn -> FileStore.load_toml_config(path) end)
      assert creds == %{}
      assert log =~ "not valid TOML"
      refute log =~ "tok-in-broken-file"
    end
  end
end
