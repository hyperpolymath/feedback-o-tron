# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.CLI do
  @moduledoc """
  Command-line interface for feedback-o-tron.

  Supports both direct CLI usage and MCP server mode for Claude integration.
  """

  alias FeedbackATron.{Channel, Consent, Review, Submitter}

  @spec main([String.t()]) :: no_return()
  def main(args) do
    case run(args) do
      {:halt, code} -> System.halt(code)
      :running -> Process.sleep(:infinity)
    end
  end

  @doc false
  @spec run([String.t()], keyword()) :: {:halt, non_neg_integer()} | :running
  def run(args, opts \\ []) do
    case parse_args(args) do
      {:serve, doors} ->
        if List.first(args) == "--mcp-server" do
          IO.puts(
            :stderr,
            "feedback-o-tron: --mcp-server is deprecated; use `feedback-o-tron serve`"
          )
        end

        Application.put_env(:feedback_a_tron, :doors, doors)

        # A door that cannot open is a startup failure, reported and fatal.
        # It used to be a crash on a failed match (an opaque CaseClauseError),
        # and before that a silent drop: `serve --no-stdio` with the intake
        # port taken would sleep forever with no door open at all.
        case Application.ensure_all_started(:feedback_a_tron) do
          {:ok, _started} ->
            :running

          {:error, {app, reason}} ->
            IO.puts(
              :stderr,
              "feedback-o-tron: #{app} did not start: " <>
                describe_start_failure(
                  reason,
                  FeedbackATron.Doors.config(doors, System.get_env())
                )
            )

            {:halt, 1}
        end

      {:submit, issue, submit_opts} ->
        submit(issue, submit_opts, opts)

      {:review, action} ->
        {:ok, _} = Application.ensure_all_started(:feedback_a_tron)

        case action do
          :list -> Review.list()
          {:discard, id} -> Review.discard(id)
          {:show, id} -> Review.run(id, Keyword.take(opts, [:ask, :browser]))
        end

      {:version} ->
        IO.puts("feedback-o-tron v#{version()}")
        {:halt, 0}

      {:help} ->
        print_help(:stdio)
        {:halt, 0}

      {:error, message} ->
        IO.puts(:stderr, "Error: #{message}")
        print_help(:stderr)
        {:halt, 1}
    end
  end

  @doc false
  @spec parse_args([String.t()]) ::
          {:serve, keyword()}
          | {:submit, map(), keyword()}
          | {:review, :list | {:show | :discard, String.t()}}
          | {:version}
          | {:help}
          | {:error, String.t()}
  def parse_args(["serve" | rest]), do: parse_serve_flags(rest, mcp_stdio: true, http: true)

  def parse_args(["--mcp-server" | rest]),
    do: parse_serve_flags(rest, mcp_stdio: true, http: true)

  def parse_args(["--version" | _]), do: {:version}
  def parse_args(["--help" | _]), do: {:help}

  def parse_args(["submit" | rest]) do
    case parse_submit_args(rest) do
      {:ok, issue, opts} -> {:submit, issue, opts}
      {:error, msg} -> {:error, msg}
    end
  end

  def parse_args(["review"]), do: {:review, :list}
  def parse_args(["review", id, "--discard"]), do: {:review, {:discard, id}}
  def parse_args(["review", "-" <> _ = flag | _]), do: {:error, "Unknown review flag: #{flag}"}
  def parse_args(["review", id]), do: {:review, {:show, id}}
  def parse_args(["review" | _]), do: {:error, "review takes one draft id"}

  def parse_args([]), do: {:help}
  def parse_args([other | _]), do: {:error, "Unknown command: #{other}"}

  defp parse_serve_flags([], doors) do
    if doors[:mcp_stdio] or doors[:http] do
      {:serve, doors}
    else
      {:error, "serve: both doors closed (--no-stdio and --no-http); nothing to serve"}
    end
  end

  defp parse_serve_flags(["--no-stdio" | rest], doors),
    do: parse_serve_flags(rest, Keyword.put(doors, :mcp_stdio, false))

  defp parse_serve_flags(["--no-http" | rest], doors),
    do: parse_serve_flags(rest, Keyword.put(doors, :http, false))

  defp parse_serve_flags(["--http-port", value | rest], doors) do
    case Integer.parse(value) do
      {port, ""} when port in 1..65535 ->
        parse_serve_flags(rest, Keyword.put(doors, :http_port, port))

      _ ->
        {:error, "Bad --http-port: #{value} (expected 1..65535)"}
    end
  end

  defp parse_serve_flags([flag | _], _doors), do: {:error, "Unknown serve flag: #{flag}"}

  defp submit(issue, submit_opts, run_opts) do
    {:ok, _} = Application.ensure_all_started(:feedback_a_tron)

    cond do
      submit_opts[:dry_run] ->
        do_submit(issue, submit_opts, run_opts)

      confirm_send(issue, submit_opts, run_opts) ->
        # The person saw the whole payload and typed y. Turn that yes into a
        # capability here — at the trusted boundary, in the process that asked
        # the question — and carry no claim about it into the opts: a value
        # any caller could construct is not proof that anybody typed anything.
        case Consent.issue(issue, submit_opts) do
          {:ok, capability} ->
            do_submit(issue, Keyword.put(submit_opts, :consent, capability), run_opts)

          {:error, :consent_service_unavailable} ->
            IO.puts(
              :stderr,
              "feedback-o-tron: the consent service is not running; refusing to send. " <>
                "Nothing was sent."
            )

            {:halt, 4}
        end

      true ->
        IO.puts(:stderr, "Not sent.")
        {:halt, 3}
    end
  end

  # SP1b pre-ledger rule: nothing leaves the machine from the CLI until a
  # person has seen the whole payload and typed yes at a terminal. The privacy
  # ledger (SP3) replaces this with a per-report ledger and standing choices.
  #
  # The yes is converted into a capability by FeedbackATron.Consent and is
  # then the only thing Submitter will accept as consent. There is no --yes
  # flag on purpose, and no non-terminal route to a capability: an assistant
  # must never type the y on a person's behalf.
  defp confirm_send(issue, submit_opts, run_opts) do
    IO.puts(payload_preview(issue, submit_opts))
    confirm = Keyword.get(run_opts, :confirm, &tty_confirm/0)
    confirm.()
  end

  defp do_submit(issue, submit_opts, run_opts) do
    submit_fun = Keyword.get(run_opts, :submit, &Submitter.submit/2)

    case submit_fun.(issue, submit_opts) do
      {:ok, id, results} ->
        IO.puts("\n" <> headline(id, results))
        print_results(results)
        {:halt, exit_code(results)}

      {:error, reason} ->
        IO.puts(:stderr, "\n❌ Submission failed: #{inspect(reason)}")
        {:halt, 1}
    end
  end

  @doc false
  @spec payload_preview(map(), keyword()) :: String.t()
  def payload_preview(issue, submit_opts) do
    platforms =
      submit_opts |> Keyword.get(:platforms, [:github]) |> Enum.map_join(", ", &to_string/1)

    labels = submit_opts |> Keyword.get(:labels, []) |> Enum.join(", ")

    optional =
      for {label, key} <- [{"Component:   ", :component}, {"Version:     ", :version}],
          value = Keyword.get(submit_opts, key),
          not is_nil(value),
          do: "#{label} #{one_line(value)}\n"

    added =
      for platform <- Keyword.get(submit_opts, :platforms, [:github]),
          fields = Channel.fixed_fields(platform, submit_opts),
          fields != [] do
        pairs = Enum.map_join(fields, ", ", fn {name, value} -> "#{name}=#{one_line(value)}" end)
        "Added for #{platform}: #{pairs}\n"
      end

    """
    About to send this report. Everything below leaves this machine; nothing else does.

    Destinations: #{platforms}
    Repository:   #{one_line(issue.repo)}
    Title:        #{one_line(issue.title)}
    Labels:       #{if labels == "", do: "(none)", else: one_line(labels)}
    #{Enum.join(optional)}#{Enum.join(added)}Body:
    #{indent(issue.body)}
    """
  end

  @doc false
  def indent(text) do
    text |> visible() |> String.split("\n") |> Enum.map_join("\n", &("    " <> &1))
  end

  @doc false
  def one_line(text), do: text |> to_string() |> visible() |> String.replace("\n", "\\n")

  # Consent is given to what is on the screen, so nothing in the report may
  # change what the screen shows. Escape sequences and carriage returns can
  # erase or overwrite text; bidirectional controls reorder it; zero-width and
  # tag characters are not drawn at all. All are printed as codes instead.
  # Zero-width (non-)joiners stay: scripts and emoji need them.
  defp hidden_characters do
    ~r/[\x{00}-\x{08}\x{0B}-\x{1F}\x{7F}-\x{9F}\x{AD}\x{200B}\x{200E}\x{200F}\x{2028}-\x{202E}\x{2060}-\x{206F}\x{FEFF}\x{E0000}-\x{E007F}]/u
  end

  defp visible(text) do
    text
    |> String.replace("\r\n", "\n")
    |> then(&Regex.replace(hidden_characters(), &1, fn char -> escape(char) end))
  end

  defp escape(<<codepoint::utf8>>), do: "\\u{#{Integer.to_string(codepoint, 16)}}"

  defp tty_confirm do
    if stdin_tty?() do
      answer = IO.gets("Send this report? [y/N] ")
      is_binary(answer) and String.downcase(String.trim(answer)) in ["y", "yes"]
    else
      IO.puts(
        :stderr,
        "feedback-o-tron: stdin is not a terminal; refusing to send without a person's yes. " <>
          "Use --dry-run to preview."
      )

      false
    end
  end

  # OTP 26+ exports :prim_tty.isatty/1 (it answers false for a pipe and for
  # a closed stdin); :io.columns/0 is the older proxy for the same question.
  # The floor is OTP 27 (issue #97), so :prim_tty is always present; the
  # fallback is kept for anyone building against an older OTP by hand.
  @doc false
  def stdin_tty? do
    if Code.ensure_loaded?(:prim_tty) and function_exported?(:prim_tty, :isatty, 1) do
      :prim_tty.isatty(:stdin) == true
    else
      match?({:ok, _}, :io.columns())
    end
  end

  defp exit_code(results), do: if(Enum.all?(results, &done?/1), do: 0, else: 1)

  # A drafted report was asked to be sent and was not.
  defp done?({:ok, %{status: :drafted_needs_human_consent}}), do: false
  defp done?({:ok, _}), do: true
  defp done?(_), do: false

  defp headline(id, results) do
    case Enum.count(results, &done?/1) do
      n when n == length(results) -> "✅ Submission #{id} completed"
      0 -> "❌ Submission #{id}: nothing was filed"
      n -> "⚠️  Submission #{id}: #{n} of #{length(results)} destinations succeeded"
    end
  end

  # Startup failures are supervision-tree terms; say what they mean when we
  # know what they mean, and never lose the term itself.
  #
  # A port collision fails closed. 49722 is in the dynamic/private range,
  # so the holder may be nothing more sinister than a temporary outgoing
  # connection the OS numbered first -- but the answer is still to stop,
  # name the address, and let a person decide. Never pick a substitute
  # port silently (callers such as the boj cartridge are wired to the
  # predictable address, and a wandering consent surface is a security
  # defect), and never kill the holder.
  @doc false
  @spec describe_start_failure(term(), FeedbackATron.Doors.config()) :: String.t()
  def describe_start_failure(
        {:http_intake_ports_occupied,
         %{http_ip: ip, primary_port: primary, fallback_port: fallback}, inner},
        _config
      ) do
    "the HTTP intake cannot bind #{:inet.ntoa(ip)}:#{primary} (primary) " <>
      "or #{:inet.ntoa(ip)}:#{fallback} (the one announced fallback): " <>
      "both addresses are already in use (eaddrinuse). Nothing was " <>
      "started, no other port was tried, and neither holder was " <>
      "disturbed. Find the holders with " <>
      "`ss -ltnp 'sport = :#{primary}'` and `ss -ltnp 'sport = :#{fallback}'` " <>
      "(Linux) or `lsof -nP -iTCP:#{primary} -sTCP:LISTEN` and " <>
      "`lsof -nP -iTCP:#{fallback} -sTCP:LISTEN` (macOS); then free one " <>
      "of them yourself, or choose another port explicitly with " <>
      "`serve --http-port N` or FEEDBACK_O_TRON_HTTP_PORT=N. " <>
      "Startup term: " <> inspect(inner)
  end

  def describe_start_failure(reason, %{http_ip: ip, http_port: port}) do
    text = inspect(reason)
    address = "#{:inet.ntoa(ip)}:#{port}"

    cond do
      String.contains?(text, "eaddrinuse") ->
        "the HTTP intake cannot bind #{address}: address already in use " <>
          "(eaddrinuse). Nothing was started, no substitute port was " <>
          "chosen, and the holder was not disturbed. Find the holder with " <>
          "`ss -ltnp 'sport = :#{port}'` (Linux) or " <>
          "`lsof -nP -iTCP:#{port} -sTCP:LISTEN` (macOS); then free " <>
          "#{address} yourself, or choose another port explicitly with " <>
          "`serve --http-port N` or FEEDBACK_O_TRON_HTTP_PORT=N. " <>
          "Startup term: " <> text

      String.contains?(text, "eacces") ->
        "the HTTP intake cannot bind #{address}: not permitted to this " <>
          "user (eacces; ports below 1024 usually need root). Choose " <>
          "another port explicitly with `serve --http-port N` or " <>
          "FEEDBACK_O_TRON_HTTP_PORT=N. Startup term: " <> text

      true ->
        text
    end
  end

  defp parse_submit_args(args) do
    with {:ok, opts} <- extract_options(args),
         {:ok, issue} <- build_issue(opts) do
      platforms = Keyword.get(opts, :platforms, [:github])

      submit_opts = [
        platforms: platforms,
        labels: Keyword.get(opts, :labels, []),
        dry_run: Keyword.get(opts, :dry_run, false),
        dedupe: not Keyword.get(opts, :skip_dedupe, false),
        repo: Keyword.get(opts, :repo),
        component: Keyword.get(opts, :component),
        version: Keyword.get(opts, :bug_version)
      ]

      {:ok, issue, submit_opts}
    end
  end

  defp extract_options(args) do
    opts = parse_flags(args, [])
    {:ok, opts}
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp parse_flags([], acc), do: Enum.reverse(acc)

  defp parse_flags(["--repo", repo | rest], acc) do
    parse_flags(rest, [{:repo, repo} | acc])
  end

  defp parse_flags(["--title", title | rest], acc) do
    parse_flags(rest, [{:title, title} | acc])
  end

  defp parse_flags(["--body", body | rest], acc) do
    parse_flags(rest, [{:body, body} | acc])
  end

  defp parse_flags(["--platform", platform | rest], acc) do
    platforms = Keyword.get(acc, :platforms, [])

    case Channel.platform_from_string(platform) do
      {:ok, name} ->
        # Refused here, so nobody is asked to confirm a report that cannot go.
        with {:error, %{error: reason}} <- Channel.built(name), do: raise("#{name} is #{reason}")
        parse_flags(rest, Keyword.put(acc, :platforms, Enum.uniq(platforms ++ [name])))

      :error ->
        known = Channel.registry() |> Map.keys() |> Enum.sort() |> Enum.join(", ")
        raise "Unknown platform: #{platform} (known: #{known})"
    end
  end

  defp parse_flags(["--skip-dedupe" | rest], acc) do
    parse_flags(rest, [{:skip_dedupe, true} | acc])
  end

  defp parse_flags(["--label", label | rest], acc) do
    labels = Keyword.get(acc, :labels, [])
    parse_flags(rest, Keyword.put(acc, :labels, [label | labels]))
  end

  defp parse_flags(["--dry-run" | rest], acc) do
    parse_flags(rest, [{:dry_run, true} | acc])
  end

  defp parse_flags(["--component", component | rest], acc) do
    parse_flags(rest, [{:component, component} | acc])
  end

  defp parse_flags(["--version", version | rest], acc) do
    parse_flags(rest, [{:bug_version, version} | acc])
  end

  defp parse_flags([unknown | _], _acc) do
    raise "Unknown flag: #{unknown}"
  end

  defp build_issue(opts) do
    title = Keyword.get(opts, :title)
    body = Keyword.get(opts, :body)
    repo = Keyword.get(opts, :repo)

    cond do
      is_nil(title) -> {:error, "Missing required --title"}
      is_nil(body) -> {:error, "Missing required --body"}
      is_nil(repo) -> {:error, "Missing required --repo"}
      true -> {:ok, %{title: title, body: body, repo: repo}}
    end
  end

  defp print_results(results) do
    Enum.each(results, fn
      {:ok, %{platform: platform, url: url}} ->
        IO.puts("  ✓ #{platform}: #{url}")

      {:ok, %{platform: platform, status: :dry_run}} ->
        IO.puts("  [DRY RUN] #{platform}: Would submit")

      {:ok, %{platform: platform, status: :drafted_needs_human_consent}} ->
        IO.puts("  ✗ #{platform}: not sent, the confirmation was not accepted; run it again")

      {:error, {:duplicate_found, existing}} ->
        IO.puts("  ✗ #{existing.platform}: already sent#{sent_where(existing)}")
        IO.puts("    To send it again anyway, add --skip-dedupe.")

      {:error, {:similar_found, matches}} ->
        titles = Enum.map_join(matches, "; ", &inspect(&1.title))
        IO.puts("  ✗ not sent: similar to a report you already sent there: #{titles}")
        IO.puts("    If this one is different, add --skip-dedupe.")

      {:error, :no_credentials} ->
        IO.puts("  ✗ no credentials found; see CREDENTIALS in feedback-o-tron --help")

      {:error, %{__exception__: true} = error} ->
        IO.puts("  ✗ #{Exception.message(error)}")

      {:error, %{platform: platform, error: error}} when is_binary(error) ->
        IO.puts("  ✗ #{platform}: #{error}")

      {:error, %{platform: platform, error: {:channel_crashed, kind}}} ->
        IO.puts(
          "  ✗ #{platform}: failed unexpectedly (#{inspect(kind)}). " <>
            "Check whether the report arrived before you send it again."
        )

      {:error, %{platform: platform, status: status} = error} ->
        IO.puts("  ✗ #{platform}: HTTP #{status}: #{inspect(error[:error])}")

      {:error, %{platform: platform, error: error}} ->
        IO.puts("  ✗ #{platform}: #{inspect(error)}")

      other ->
        IO.puts("  ? #{inspect(other)}")
    end)
  end

  defp sent_where(existing) do
    date = " on #{DateTime.to_date(existing.submitted_at)}"
    if url = existing.result[:url], do: "#{date}: #{url}", else: date
  end

  defp print_help(device) do
    IO.puts(device, """
    feedback-o-tron v#{version()} - multi-platform feedback and bug-report submission

    USAGE:
        feedback-o-tron serve [--no-stdio] [--no-http] [--http-port N]
        feedback-o-tron submit --repo REPO --title TITLE --body BODY [OPTIONS]
        feedback-o-tron review [ID [--discard]]
        feedback-o-tron --version
        feedback-o-tron --help

    SERVE:
        Runs the engine in this process and opens its doors: the MCP server on
        stdin/stdout (for Claude Code and other MCP hosts) and the HTTP intake
        on 127.0.0.1:49722 (for boj and local tools). With the MCP door open
        the process exits when stdin closes; with --no-stdio it runs until
        stopped (Ctrl-C or SIGTERM). Environment: FEEDBACK_O_TRON_HTTP_PORT,
        FEEDBACK_O_TRON_HTTP_BIND.
        --no-stdio          Do not open the MCP door
        --no-http           Do not open the HTTP intake
        --http-port N       HTTP intake port (default 49722; if occupied,
                            falls back once, loudly, to 17322, then fails)

    SUBMIT OPTIONS:
        --repo REPO         Target repository (owner/repo, or product for Bugzilla)
        --title TITLE       Issue title
        --body BODY         Issue body (Markdown)
        --platform NAME     github (default), gitlab, bitbucket, codeberg, bugzilla; repeatable.
                            Experimental: discord, discourse, jira, mailman, matrix, nntp, sourcehut.
                            Not built yet, and refused: email (use mailman), reddit
        --label LABEL       Apply a label; repeatable
        --component NAME    Bugzilla component
        --version VER       Bugzilla version
        --skip-dedupe       Send even if the same or a similar report was already sent there
        --dry-run           Print what would be sent and send nothing

        Without --dry-run the full payload is printed and you are asked
        "Send this report? [y/N]". Nothing is sent without a y typed at a
        terminal; there is no --yes flag.
        Exit codes: 0 sent (or dry run); 1 bad arguments or a destination
        failed; 3 not sent.

    REVIEW (experimental, GitHub only):
        Without an ID, lists the drafts an assistant left for you. With one,
        shows it, asks, and opens GitHub's new-issue page filled in, for you to
        submit. Needs no token. Opening the page gives GitHub the text, so it
        is asked first and refused without a terminal. Drafts are private files
        and expire after 14 days; --discard deletes one now.
        Exit codes: 0 handed over; 1 no such draft; 3 nothing was opened.

    CREDENTIALS:
        GitHub: `gh auth login` (the gh CLI's token is used), or GITHUB_TOKEN.
        Others: GITLAB_TOKEN, BITBUCKET_TOKEN, CODEBERG_TOKEN,
        BUGZILLA_API_KEY (or BUGZILLA_USERNAME + BUGZILLA_PASSWORD).

    MCP INTEGRATION (Claude Code):
        claude mcp add feedback-o-tron -- /full/path/to/feedback-o-tron serve
        or, in the MCP settings file:
        {
          "feedback-o-tron": {
            "command": "/full/path/to/feedback-o-tron",
            "args": ["serve"]
          }
        }
    """)
  end

  defp version do
    case Application.load(:feedback_a_tron) do
      :ok -> :ok
      {:error, {:already_loaded, _}} -> :ok
    end

    case Application.spec(:feedback_a_tron, :vsn) do
      vsn when is_list(vsn) -> List.to_string(vsn)
      _ -> "unknown"
    end
  end
end
