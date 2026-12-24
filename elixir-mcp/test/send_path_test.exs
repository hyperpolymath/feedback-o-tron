# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# The path from a person's yes to a platform, against fakes. Nothing here can
# reach a real platform: every HTTP request is answered by a plug inside this
# VM, and `gh` is a script written by the test.
defmodule FeedbackATron.SendPathTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias FeedbackATron.{Channel, Channels, CLI, Consent, Deduplicator, RateLimiter, Retry}
  alias FeedbackATron.Submitter

  setup do
    names = ~w(GITHUB_TOKEN GH_TOKEN CODEBERG_TOKEN BITBUCKET_TOKEN BUGZILLA_API_KEY BUGZILLA_URL
               DISCORD_WEBHOOK_URL SMTP_HOST SMTP_PASSWORD PATH)

    env = Map.new(names, &{&1, System.get_env(&1)})
    req = Req.default_options()
    dir = Path.join(System.tmp_dir!(), "fot-send-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    for name <- names, name != "PATH", do: System.delete_env(name)
    Deduplicator.clear()
    reset_cooldowns()

    on_exit(fn ->
      System.put_env(env)
      Req.default_options(req)
      # The sends below start cooldowns that would refuse other tests' sends.
      reset_cooldowns()
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir, title: "send path #{System.unique_integer([:positive])}"}
  end

  defp reset_cooldowns, do: Enum.each(Map.keys(Channel.registry()), &RateLimiter.reset/1)

  # Answers every request in this VM, and reports it to the test. Also plays
  # the DNS-over-HTTPS resolver.
  defp fake_platforms(status, body) do
    test = self()

    Req.default_options(
      plug: fn conn ->
        {:ok, sent, conn} = Plug.Conn.read_body(conn)

        {status, answer} =
          if conn.request_path == "/dns-query" do
            {200, %{"Answer" => [%{"type" => 1, "data" => "127.0.0.1"}]}}
          else
            send(test, {:request, conn.host, Map.new(conn.req_headers), sent})
            {status, body}
          end

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(status, Jason.encode!(answer))
      end
    )
  end

  defp requests(acc \\ []) do
    receive do
      {:request, host, headers, body} -> requests([{host, headers, body} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp fake_gh(dir, script) do
    path = Path.join(dir, "gh")
    calls = Path.join(dir, "calls")
    File.write!(path, "#!/bin/sh\necho \"$2\" >> #{calls}\n#{script}\n")
    File.chmod!(path, 0o755)
    System.put_env("PATH", "#{dir}:#{System.get_env("PATH")}")
    fn -> calls |> File.read!() |> String.split() |> Enum.count(&(&1 == "create")) end
  end

  defp consented(issue, opts) do
    {:ok, token} = Consent.issue(issue, opts)
    Submitter.submit(issue, [{:consent, token} | opts])
  end

  defp report(title), do: %{title: title, body: "body", repo: "o/r"}

  describe "one yes files one report" do
    test "a 5xx is not re-sent: the report may have been filed", %{title: title} do
      System.put_env("BITBUCKET_TOKEN", "t")
      fake_platforms(503, %{})

      {:ok, _, [{:error, %{status: 503}}]} = consented(report(title), platforms: [:bitbucket])
      assert length(requests()) == 1
    end

    test "Bugzilla's 201 is success, not an unknown answer to retry", %{title: title} do
      System.put_env("BUGZILLA_API_KEY", "k")
      fake_platforms(201, %{"id" => 7})

      {:ok, _, [{:ok, %{bug_id: 7}}]} = consented(report(title), platforms: [:bugzilla])
      assert length(requests()) == 1
    end

    test "a rejected gh login is reported once, with gh's own words", %{dir: dir, title: title} do
      System.put_env("GITHUB_TOKEN", "t")
      creates = fake_gh(dir, "echo 'HTTP 401: Bad credentials' >&2; exit 1")

      {:ok, _, [{:error, error}]} = consented(report(title), platforms: [:github])
      assert %FeedbackATron.Error.AuthenticationError{reason: reason} = error
      assert reason =~ "Bad credentials"
      assert creates.() == 1
    end

    test "only an attempt the platform never took is repeated" do
      alias FeedbackATron.Error.{NetworkError, PlatformError, RateLimitError}

      for sent_nothing <- [
            :econnrefused,
            %RateLimitError{},
            %{platform: :jira, status: 429},
            %{platform: :jira, error: %Req.TransportError{reason: :econnrefused}},
            %{platform: :jira, error: {:dns_failed, :no_records}},
            %NetworkError{reason: inspect(%Req.TransportError{reason: :nxdomain})}
          ],
          do: assert(Retry.not_received?(sent_nothing), inspect(sent_nothing))

      for maybe_filed <- [
            :timeout,
            :closed,
            %PlatformError{status: 500},
            %PlatformError{status: nil},
            %{platform: :jira, status: 502},
            %{platform: :jira, error: %Req.TransportError{reason: :timeout}},
            %NetworkError{reason: inspect(%Req.TransportError{reason: :closed})},
            :something_else
          ],
          do: refute(Retry.not_received?(maybe_filed), inspect(maybe_filed))
    end
  end

  describe "what consent covers" do
    test "the Bugzilla component and version, not only the text", %{title: title} do
      opts = [platforms: [:bugzilla], component: "kernel", version: "42"]

      for changed <- [Keyword.put(opts, :component, "x"), Keyword.put(opts, :severity, "urgent")] do
        {:ok, token} = Consent.issue(report(title), opts)

        capture_log(fn ->
          assert {:error, :payload_mismatch} = Consent.redeem(token, report(title), changed)
        end)
      end

      {:ok, token} = Consent.issue(report(title), opts)
      assert :ok = Consent.redeem(token, report(title), [{:dry_run, false} | opts])
    end

    test "the preview shows what a channel adds by itself" do
      preview = CLI.payload_preview(report("t"), platforms: [:bugzilla, :github])
      assert preview =~ "Added for bugzilla: component=distribution, op_sys=Linux"
      refute preview =~ "Added for github"
    end

    test "nothing in a report can change what the preview shows" do
      preview =
        CLI.payload_preview(
          %{
            title: "ok\nLabels:       (none)",
            body:
              "evil\e[2K\rharmless \u202Edesrever \u{E0041}tag\r\nnext \u{1F469}\u200D\u{1F4BB}",
            repo: "o/r"
          },
          platforms: [:github]
        )

      refute preview =~ "\e"
      refute preview =~ "\r"
      assert preview =~ ~S(    evil\u{1B}[2K\u{D}harmless \u{202E}desrever \u{E0041}tag)
      assert preview =~ ~S(Title:        ok\nLabels:)
      assert preview =~ "    next \u{1F469}\u200D\u{1F4BB}"
    end
  end

  describe "several platforms, several runs" do
    test "one report goes to every platform named", %{dir: dir, title: title} do
      System.put_env("GITHUB_TOKEN", "t")
      System.put_env("CODEBERG_TOKEN", "t")
      fake_gh(dir, "echo https://github.com/o/r/issues/1")
      fake_platforms(201, %{"html_url" => "https://codeberg.org/o/r/issues/1"})

      assert {:ok, _, [{:ok, %{platform: :github}}, {:ok, %{platform: :codeberg}}]} =
               consented(report(title), platforms: [:github, :codeberg])
    end

    test "the same product on another Bugzilla is another destination", %{title: title} do
      System.put_env("BUGZILLA_API_KEY", "k")
      fake_platforms(201, %{"id" => 7})

      send_it = fn ->
        RateLimiter.reset(:bugzilla)
        consented(report(title), platforms: [:bugzilla])
      end

      System.put_env("BUGZILLA_URL", "https://bugzilla.one.example")
      assert {:ok, _, [{:ok, _}]} = send_it.()
      assert {:ok, _, [{:error, {:duplicate_found, _}}]} = send_it.()

      System.put_env("BUGZILLA_URL", "https://bugzilla.two.example")
      assert {:ok, _, [{:ok, _}]} = send_it.()
      assert length(requests()) == 2
    end

    test "case matters in a room id and not in a repository or host name", %{title: title} do
      sent = report(title)
      place = &Channel.destination(:matrix, %{homeserver: &1, room_id: &2})
      :ok = Deduplicator.record(sent, :matrix, %{}, place.("https://M.example", "!AbC:m"))

      check = fn issue, server, room ->
        Deduplicator.check(issue, :matrix, place.(server, room))
      end

      assert {:ok, :unique} = check.(sent, "https://m.example", "!abc:m")
      assert {:duplicate, _} = check.(sent, "https://m.example", "!AbC:m")
      assert {:duplicate, _} = check.(%{sent | repo: "O/R"}, "https://m.example", "!AbC:m")
    end

    test "Mailman needs an SMTP server only when it sends by SMTP" do
      web = %{hyperkitty_url: "https://l.example", api_key: "k", list_address: "l@example.org"}
      assert :ok = Channels.Mailman.validate_creds(web)

      assert {:error, "SMTP server" <> _} =
               Channels.Mailman.validate_creds(%{list_address: "l@example.org"})

      fake_platforms(201, %{"url" => "https://l.example/1"})
      assert {:ok, %{url: "https://l.example/1"}} = Channels.Mailman.submit(report("t"), web, [])
    end

    test "a destination names the place and holds no secret" do
      for {platform, cred, expected} <- [
            {:github, %{token: "SECRET"}, nil},
            {:bugzilla, %{token: "SECRET", base_url: "https://u:SECRET@b.example:8443/x/"},
             "b.example:8443/x"},
            {:matrix, %{access_token: "SECRET", homeserver: "https://m.example", room_id: "!r:m"},
             "m.example !r:m"},
            {:mailman, %{list_address: "l@example.org", smtp_password: "SECRET"},
             "l@example.org"},
            {:discord, %{webhook_url: "https://discord.com/api/webhooks/12/SECRET"}, "webhook 12"}
          ] do
        assert {platform, expected} == {platform, Channel.destination(platform, cred)}
      end
    end

    test "a later process recognises a report that was already sent", %{dir: dir, title: title} do
      # Two processes, one state directory: what two CLI runs share.
      start = fn ->
        {:ok, pid} = GenServer.start_link(Deduplicator, state_dir: Path.join(dir, "state"))
        pid
      end

      stop_registered_table()
      issue = report(title)
      first = start.()
      result = %{platform: :github, url: "https://github.com/o/r/issues/1"}
      :ok = GenServer.call(first, {:record, issue, :github, result, "here"})
      GenServer.stop(first)

      second = start.()

      assert {:duplicate, %{result: %{url: "https://github.com/o/r/issues/1"}}} =
               GenServer.call(second, {:check, issue, :github, "here"})

      assert {:duplicate, _} = GenServer.call(second, {:check, issue, nil, nil})
      assert {:ok, :unique} = GenServer.call(second, {:check, issue, :github, "there"})
      assert {:ok, :unique} = GenServer.call(second, {:check, issue, :gitlab, nil})

      assert {:ok, :unique} =
               GenServer.call(second, {:check, %{issue | repo: "another/repo"}, :github, nil})

      # Another process sends while this one is running, then writes garbage.
      history = Path.join(dir, "state/submissions.jsonl")
      refute File.read!(history) =~ "\"body\""
      File.write!(history, "not json\n" <> File.read!(history) <> "{\"hash\":1}\n")
      assert {:duplicate, _} = GenServer.call(second, {:check, issue, :github, "here"})
      GenServer.stop(second)
    end

    # The history table has a fixed name, so the application's own process has
    # to be out of the way.
    defp stop_registered_table do
      :ok = Supervisor.terminate_child(FeedbackATron.Supervisor, Deduplicator)
      on_exit(fn -> Supervisor.restart_child(FeedbackATron.Supervisor, Deduplicator) end)
    end
  end

  describe "a channel that cannot send" do
    test "a missing gh is an answer, not a crash", %{dir: dir, title: title} do
      System.put_env("GITHUB_TOKEN", "t")
      System.put_env("PATH", dir)
      engine = Process.whereis(Submitter)

      {:ok, _, [{:error, %{error: error}}]} = consented(report(title), platforms: [:github])
      assert error =~ "gh is not installed"
      assert Process.whereis(Submitter) == engine
    end

    for platform <- [:email, :reddit] do
      test "#{platform} says it is not built yet, at every door", %{title: title} do
        platform = unquote(platform)
        name = Atom.to_string(platform)

        # Fully configured, so that nothing else can be the reason.
        System.put_env("SMTP_HOST", "mail.example.org")
        System.put_env("SMTP_PASSWORD", "hunter2")
        fake_platforms(200, %{"access_token" => "t"})

        # Consented, drafted by an assistant, and a dry run.
        opts = [platforms: [platform]]

        for submit <- [
              fn -> consented(report(title), opts) end,
              fn -> Submitter.submit(report(title), opts) end,
              fn -> Submitter.submit(report(title), [{:dry_run, true} | opts]) end
            ] do
          assert {:ok, _, [{:error, %{platform: ^platform, error: "not built yet." <> _}}]} =
                   submit.()
        end

        args = ~w(submit --repo o/r --title t --body b --platform #{name})
        assert {:error, message} = CLI.parse_args(args)
        assert message =~ "#{name} is not built yet."
        assert {:error, ^message} = CLI.parse_args(args ++ ["--dry-run"])

        answer =
          Plug.Test.conn(
            :post,
            "/api/v1/submit_feedback",
            Jason.encode!(%{title: title, body: "b", repo: "o/r", platforms: [name]})
          )
          |> Plug.Conn.put_req_header("content-type", "application/json")
          |> FeedbackATron.HTTPIntake.Router.call([])

        [result] = Jason.decode!(answer.resp_body)["results"]

        assert %{"platform" => ^name, "status" => "error", "error" => "not built yet." <> _} =
                 result

        assert requests() == []
      end
    end

    test "a crash inside a channel reports its kind and no terms", %{title: title} do
      System.put_env("CODEBERG_TOKEN", "tok-crash")
      Req.default_options(plug: fn _ -> raise "quoting tok-crash" end)

      {result, log} = with_log(fn -> consented(report(title), platforms: [:codeberg]) end)
      assert {:ok, _, [{:error, %{error: {:channel_crashed, RuntimeError}}}]} = result
      refute log =~ "tok-crash"
    end

    test "a plain-HTTP Bugzilla is refused before anything is sent", %{title: title} do
      System.put_env("BUGZILLA_API_KEY", "k")
      System.put_env("BUGZILLA_URL", "http://bugzilla.example.org")
      fake_platforms(200, %{"id" => 1})

      {:ok, _, [{:error, %{error: error}}]} = consented(report(title), platforms: [:bugzilla])
      assert error =~ "HTTPS"
      assert requests() == []
    end
  end

  describe "channel requests" do
    test "the Discord webhook URL is never the result" do
      fake_platforms(200, %{"id" => "9", "channel_id" => "5"})
      cred = %{webhook_url: "https://discord.com/api/webhooks/1/HOOKSECRET"}
      assert {:ok, %{url: url}} = Channels.Discord.submit(report("t"), cred, [])
      assert url == "discord message 9 in channel 5"
    end

    test "Bugzilla credentials go where that installation reads them" do
      fake_platforms(200, %{"id" => 1})
      send_to = fn cred -> Channels.Bugzilla.submit(report("t"), cred, []) end

      send_to.(%{token: "k", base_url: "https://bugzilla.redhat.com"})
      send_to.(%{token: "k", base_url: "https://bugzilla.example.org"})
      send_to.(%{username: "u", password: "p", base_url: "https://bugzilla.example.org"})

      [red_hat, key, login] =
        for {_, headers, body} <- requests(), do: {headers["authorization"], Jason.decode!(body)}

      assert {"Bearer k", body} = red_hat
      refute Map.has_key?(body, "Bugzilla_api_key")
      assert {nil, %{"Bugzilla_api_key" => "k"}} = key
      assert {nil, %{"Bugzilla_login" => "u", "Bugzilla_password" => "p"}} = login
    end

    test "every HTTP channel completes a send against a platform that says yes" do
      cases = [
        {:bitbucket, %{token: "t"}, 201, %{"links" => %{"html" => %{"href" => "https://b/1"}}}},
        {:codeberg, %{token: "t"}, 201, %{"html_url" => "https://c/1"}},
        {:bugzilla, %{token: "t"}, 201, %{"id" => 1}},
        {:discourse, %{base_url: "https://f.example", api_key: "k", api_username: "u"}, 200,
         %{"topic_id" => 1, "topic_slug" => "s"}},
        {:jira, %{base_url: "https://j.example", token: "t", project_key: "P"}, 201,
         %{"key" => "P-1"}},
        {:matrix, %{homeserver: "https://m.example", access_token: "t", room_id: "!r:m"}, 200,
         %{"event_id" => "$1"}},
        {:discord, %{token: "Bot t", channel_id: "5"}, 200, %{"id" => "9"}},
        {:mailman, %{hyperkitty_url: "https://l.example", api_key: "k", list_id: "x"}, 201,
         %{"url" => "https://l/1"}},
        # One answer for both requests: the tracker lookup and the ticket.
        {:sourcehut, %{token: "t", tracker: "~u/t"}, 200,
         %{"id" => 3, "data" => %{"submitTicket" => %{"id" => 1, "ref" => "1"}}}}
      ]

      for {platform, cred, status, answer} <- cases do
        fake_platforms(status, answer)
        {:ok, channel} = Channel.get(platform)
        assert {platform, :ok} == {platform, channel.validate_creds(cred)}
        assert {:ok, %{platform: ^platform, url: url}} = channel.submit(report("t"), cred, [])
        assert is_binary(url)
        assert {_, _, body} = List.last(requests())
        assert body =~ "body"
      end
    end

    test "GitLab files through glab, with its labels", %{dir: dir} do
      path = Path.join(dir, "glab")

      File.write!(path, """
      #!/bin/sh
      printf '%s|' "$@" > #{dir}/args
      echo "$GITLAB_TOKEN" > #{dir}/token
      echo "- Creating issue in o/r" >&2
      echo "#4 t (just now)"
      echo " https://gitlab.com/o/r/-/issues/4"
      """)

      File.chmod!(path, 0o755)
      System.put_env("PATH", "#{dir}:#{System.get_env("PATH")}")

      assert {:ok, %{url: "https://gitlab.com/o/r/-/issues/4"}} =
               Channels.GitLab.submit(report("t"), %{token: "gl"}, labels: ["a", "b"])

      assert File.read!(Path.join(dir, "token")) == "gl\n"

      assert File.read!(Path.join(dir, "args")) ==
               "issue|create|--repo|o/r|--title|t|--description|body|--label|a,b|"
    end
  end
end
