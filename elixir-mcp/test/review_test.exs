# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# From an assistant's draft to a page the person can submit. The browser is a
# function in this VM, so nothing here can reach GitHub.
defmodule FeedbackATron.ReviewTest do
  use ExUnit.Case, async: false

  import Bitwise
  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  alias FeedbackATron.{AuditLog, CLI, Consent, Deduplicator, Drafts, Handoff, Review}
  alias FeedbackATron.MCP.Tools.SubmitFeedback
  alias FeedbackATron.Synthesis.{FormRenderer, TemplateCache, TemplateFetcher}

  @form_file Path.expand("../../.github/ISSUE_TEMPLATE/bug.yml", __DIR__)

  setup do
    saved = Application.fetch_env!(:feedback_a_tron, :state_dir)
    dir = Path.join(System.tmp_dir!(), "fot-review-#{System.unique_integer([:positive])}")
    Application.put_env(:feedback_a_tron, :state_dir, dir)
    Deduplicator.clear()

    on_exit(fn ->
      Application.put_env(:feedback_a_tron, :state_dir, saved)
      File.rm_rf!(dir)
    end)

    {:ok, drafts: Path.join(dir, "drafts")}
  end

  defp report(changes \\ %{}),
    do: Map.merge(%{repo: "o/r", title: "It breaks", body: "line one\nline two"}, changes)

  defp save!(report, labels \\ []) do
    {:ok, draft} = Drafts.save(report, labels)
    draft
  end

  # What a door answers for one report.
  defp from_door(params) do
    {:ok, [%{text: text}]} = SubmitFeedback.execute(params, %{})
    [_summary, json] = String.split(text, "\n\n", parts: 2)
    [result] = Jason.decode!(json)["results"]
    result
  end

  # Runs the review with a person who gives `answers`, in order. Returns the
  # exit code, everything printed, and the links that were opened. A question
  # that nobody planned for is answered with Enter.
  defp review(id, answers, browser_says \\ :ok) do
    test = self()
    forget_opened()
    {:ok, person} = Agent.start_link(fn -> answers end)

    ask = fn prompt ->
      send(test, {:asked, prompt, opened()})

      Agent.get_and_update(person, fn
        [] -> {"\n", []}
        [fun | rest] when is_function(fun) -> {fun.(), rest}
        [text | rest] -> {text <> "\n", rest}
      end)
    end

    browser = fn link ->
      send(test, {:opened, link})
      browser_says
    end

    {{:halt, code}, out} =
      with_io(fn ->
        {result, err} = with_io(:stderr, fn -> Review.run(id, ask: ask, browser: browser) end)
        IO.puts(err)
        result
      end)

    {code, out, opened()}
  end

  # Without taking the messages out of the mailbox.
  defp opened do
    {:messages, messages} = Process.info(self(), :messages)
    for {:opened, link} <- messages, do: link
  end

  defp forget_opened do
    receive do
      {:opened, _} -> forget_opened()
    after
      0 -> :ok
    end
  end

  defp query(link), do: link |> URI.parse() |> Map.fetch!(:query) |> URI.query_decoder()

  # Text that is awkward for a link, a terminal, a file or JSON.
  @pieces [
            "a",
            " ",
            "\n",
            "\r\n",
            "\t",
            "&",
            "=",
            "?",
            "#",
            "%",
            "%41",
            "+",
            "/",
            "\\",
            "\"",
            "'"
          ] ++
            ["<b>", "```", "é", "語", "👩\u200D💻", "\u202E", "\u200B", "\e[2K", "\0", "\u{E0041}"]

  defp awkward(max), do: Enum.map_join(0..:rand.uniform(max), fn _ -> Enum.random(@pieces) end)

  describe "the words stay the same" do
    test "from the file to the screen and to the link, for 1000 awkward reports" do
      :rand.seed(:exsss, {2026, 12, 25})

      for _ <- 1..1000 do
        title = "t" <> awkward(20)
        body = awkward(150)
        draft = save!(report(%{title: title, body: body}))
        assert {:ok, ^draft} = Drafts.load(draft.id)

        {:ok, link} = Handoff.link(draft)
        assert Enum.to_list(query(link)) == [{"title", title}, {"body", body}]

        # Every code on the screen turned back into its character gives the
        # text that is handed over. Line ends are the one thing not shown.
        shown = Review.preview(draft)
        refute shown =~ ~r/[\x{00}-\x{08}\x{0B}-\x{1F}\x{200B}\x{202E}\x{E0041}]/u
        [_, shown_body] = String.split(shown, "Body:\n", parts: 2)

        read_back =
          shown_body
          |> String.split("\n")
          |> Enum.map_join("\n", &String.replace_prefix(&1, "    ", ""))
          |> then(
            &Regex.replace(~r/\\u\{([0-9A-F]+)\}/, &1, fn _, hex ->
              <<String.to_integer(hex, 16)::utf8>>
            end)
          )

        assert read_back == String.replace(body, "\r\n", "\n") <> "\n"
        Drafts.delete(draft.id)
      end
    end

    test "from an assistant to the page, without typing the report again" do
      body = "It stops.\n\n```\nerror & <trace> 100%\n```\n"
      result = from_door(%{"repo" => "o/r", "title" => "It breaks", "body" => body})

      assert %{"status" => "drafted_needs_human_consent", "draft_id" => id} = result
      assert result["detail"] =~ "feedback-o-tron review #{id}"

      assert {0, _out, [link]} = review(id, ["y"])
      assert "https://github.com/o/r/issues/new?" <> _ = link
      assert Map.new(query(link)) == %{"title" => "It breaks", "body" => body}
    end

    test "a form's text answers go in its fields, and its choices are left to the person" do
      {:ok, form} = TemplateFetcher.parse_form(File.read!(@form_file), "bug.yml")
      repo = "o/form-#{System.unique_integer([:positive])}"
      TemplateCache.put({repo, "bug.yml"}, form)

      answers = %{
        "what-happened" => "It stops.",
        "repro-steps" => "1. run\n2. wait",
        "version" => "1.0.0",
        "component" => "CLI",
        "logs" => "trace & more"
      }

      %{"draft_id" => id} =
        from_door(%{
          "repo" => repo,
          "title" => "It breaks",
          "body" => "ignored",
          "template" => "bug.yml",
          "template_data" => answers
        })

      assert {0, out, [link]} = review(id, ["y"])

      assert Map.new(query(link)) ==
               answers
               |> Map.delete("component")
               |> Map.merge(%{"title" => "It breaks", "template" => "bug.yml"})

      for {_, answer} <- answers, line <- String.split(answer, "\n"), do: assert(out =~ line)
      assert out =~ "Choose this one on the page: Component: CLI"
      refute out =~ "Choose this one on the page: Environment"

      # Copying gives the body the form itself would make: a log stays a log,
      # and the report is recognised if it is drafted again.
      made_by_form = FormRenderer.render(form, answers)
      assert made_by_form =~ "```shell\ntrace & more\n```"
      assert {0, out, []} = review(id, ["p"])
      assert File.read!(hd(Regex.run(~r{\S+\.md}, out))) == made_by_form
      assert out =~ "https://github.com/#{repo}/issues/new?template=bug.yml\n"
    end

    test "a form field cannot pose as one of GitHub's own parameters" do
      field = &%{id: &1, label: &1, fillable: true, render: nil, value: "from #{&1}"}
      form = %{template: "f.yml", fields: Enum.map(~w(title assignees body ok), field)}
      draft = save!(Map.put(report(), :form, form))

      {:ok, link} = Handoff.link(draft)

      assert Enum.to_list(query(link)) ==
               [{"title", "It breaks"}, {"template", "f.yml"}, {"ok", "from ok"}]

      assert Enum.map(Handoff.by_hand(draft), & &1.id) == ~w(title assignees body)
    end
  end

  describe "a draft that changed" do
    test "after it was made is refused", %{drafts: dir} do
      draft = save!(report())
      path = Path.join(dir, draft.id <> ".json")
      File.write!(path, String.replace(File.read!(path), "line two", "line 2"))

      assert {1, out, []} = review(draft.id, ["y"])
      assert out =~ "changed after it was made"
    end

    test "after it was shown changes nothing", %{drafts: dir} do
      draft = save!(report())

      swap = fn ->
        for name <- File.ls!(dir), do: File.write!(Path.join(dir, name), "something else")
        "y\n"
      end

      assert {0, _out, [link]} = review(draft.id, [swap])
      assert {"body", "line one\nline two"} in query(link)
    end

    test "cannot be opened with a yes that was given to another text" do
      field = %{id: "logs", label: "Logs", fillable: true, render: nil, value: "shown"}
      draft = save!(Map.put(report(), :form, %{template: "f.yml", fields: [field]}))
      browser = fn _ -> flunk("opened") end

      for changed <- [
            %{draft | title: "x"},
            %{draft | body: "x"},
            %{draft | repo: "o/x"},
            # The same words on the screen, other words in the link.
            %{draft | fields: [%{field | value: "not shown"}]}
          ] do
        {:ok, token} = Handoff.approve(draft)

        capture_log(fn ->
          assert {:error, :payload_mismatch} = Handoff.open(changed, token, browser)
        end)
      end
    end
  end

  describe "nothing leaves early" do
    test "no page is open when the question is asked, and only y opens one" do
      draft = save!(report())

      for answer <- ["", "n", "N", "no", "open", "ye", "yy"] do
        assert {3, out, []} = review(draft.id, [answer])
        assert out =~ "Nothing was opened"
      end

      assert {3, _, []} = review(draft.id, [fn -> :eof end])
      assert {0, _, []} = review(draft.id, ["p"])
      assert {0, _, [_]} = review(draft.id, ["y"])

      # Each run asks what to do first, and says what opening means.
      {:messages, messages} = Process.info(self(), :messages)
      choices = for {:asked, "Open it" <> _, opened} <- messages, do: opened
      assert choices == List.duplicate([], 10)
    end

    test "opening needs a yes that is real, unused and for a page" do
      draft = save!(report())
      browser = fn _ -> flunk("opened") end
      {:ok, for_sending} = Consent.issue(draft, platforms: [:github])
      {:ok, used} = Handoff.approve(draft)
      :ok = Handoff.open(draft, used, fn _ -> :ok end)

      capture_log(fn ->
        for token <- [nil, :human_confirmed, "guess", for_sending, used],
            do: assert({:error, _} = Handoff.open(draft, token, browser))
      end)
    end

    test "without a terminal the report is shown and nothing is opened" do
      draft = save!(report())

      {_, err} =
        with_io(:stderr, fn ->
          out =
            capture_io(fn ->
              assert {:halt, 3} = Review.run(draft.id, browser: fn _ -> flunk("opened") end)
            end)

          assert out =~ "line two"
        end)

      assert err =~ "not a terminal"
    end

    test "the repository cannot turn the link into another address" do
      for repo <- ["o/r/../../x", "o/..", "o/r?a=b", "o/r#x", "@evil.example/r", "o", "o/r\n", ""] do
        draft = save!(report(%{repo: repo}))
        assert {1, out, []} = review(draft.id, ["y"])
        assert out =~ "does not name a GitHub repository"
      end
    end
  end

  describe "a long report" do
    test "is offered for pasting, whole, and never put in a link" do
      body = String.duplicate("long line & more\n", 1000)
      draft = save!(report(%{body: body}))

      assert {3, out, []} = review(draft.id, ["y"])
      assert out =~ "too long for a link"

      assert {0, out, []} = review(draft.id, ["p"])
      [path] = Regex.run(~r{\S+\.md}, out)
      assert File.read!(path) == body
      assert out =~ "https://github.com/o/r/issues/new\n"
    end

    test "the limit is on the link, not on the text" do
      # An e-acute is one character, two bytes, and six characters in a link.
      assert {:ok, link} = Handoff.link(save!(report(%{body: String.duplicate("é", 1300)})))
      assert byte_size(link) <= 8000

      assert {:error, :too_long} =
               Handoff.link(save!(report(%{body: String.duplicate("é", 1400)})))
    end
  end

  describe "afterwards" do
    test "the person says it was filed: the draft goes and the report is remembered" do
      draft = save!(report())
      assert {0, _, [_]} = review(draft.id, ["y", "https://github.com/O/r/issues/12"])

      assert {:error, :not_found} = Drafts.load(draft.id)
      assert {:duplicate, %{result: %{url: url}}} = Deduplicator.check(report(), :github)
      assert url == "https://github.com/O/r/issues/12"

      # A draft made elsewhere, or before, says so when it is reviewed.
      again = save!(report())
      assert {3, out, []} = review(again.id, [""])
      assert out =~ "You already filed this report: #{url}"
    end

    test "anything but an issue in that repository keeps the draft" do
      draft = save!(report())

      for address <- [
            "",
            "yes",
            "https://github.com/o/other/issues/1",
            "https://github.com/o/r/issues/1/../../x",
            "https://github.com/o/r/issues/new"
          ] do
        assert {0, _, _} = review(draft.id, ["y", address])
        assert {:ok, ^draft} = Drafts.load(draft.id)
      end

      assert {:ok, :unique} = Deduplicator.check(report(), :github)
    end

    test "without a browser the person gets the address, after the yes" do
      draft = save!(report())
      {:ok, link} = Handoff.link(draft)

      assert {0, out, _} = review(draft.id, ["y"], :error)
      assert out =~ link
      assert {3, out, _} = review(draft.id, ["n"], :error)
      refute out =~ link
    end

    test "the audit log says what was handed over, and never its text" do
      marker = "private words #{System.unique_integer([:positive])}"
      draft = save!(report(%{title: "audited #{marker}", body: marker <> " in the body"}))
      {0, _, _} = review(draft.id, ["y"])

      log = File.read!(AuditLog.stats().log_file)
      assert log =~ "link opened"
      refute log =~ marker <> " in the body"
    end
  end

  describe "keeping drafts" do
    test "only their owner can read them", %{drafts: dir} do
      draft = save!(report())
      {:ok, body} = Drafts.export_body(draft)
      mode = &(File.stat!(&1).mode &&& 0o777)

      assert mode.(dir) == 0o700
      for path <- [body, Path.join(dir, draft.id <> ".json")], do: assert(mode.(path) == 0o600)
    end

    test "the same report is one draft; another text is another", %{drafts: dir} do
      assert save!(report()).id == save!(report()).id
      refute save!(report()).id == save!(report(), ["bug"]).id
      assert length(File.ls!(dir)) == 2
    end

    test "they expire, and --discard forgets one now", %{drafts: dir} do
      old = save!(report())
      File.touch!(Path.join(dir, old.id <> ".json"), System.os_time(:second) - 15 * 86_400)
      assert {:error, :not_found} = Drafts.load(old.id)

      draft = save!(report())
      {:ok, body} = Drafts.export_body(draft)
      capture_io(fn -> assert {:halt, 0} = CLI.run(["review", draft.id, "--discard"]) end)
      assert {:error, :not_found} = Drafts.load(draft.id)
      refute File.exists?(body)
    end

    test "the copy for pasting goes with its draft, however new it is", %{drafts: dir} do
      expired = fn ->
        draft = save!(report())
        {:ok, body} = Drafts.export_body(draft)
        File.touch!(Path.join(dir, draft.id <> ".json"), System.os_time(:second) - 15 * 86_400)
        {draft.id, body}
      end

      {_id, body} = expired.()
      assert Drafts.list() == []
      refute File.exists?(body)

      {id, body} = expired.()
      Drafts.delete(id)
      refute File.exists?(body)
    end

    test "an id is never used as a path", %{drafts: dir} do
      save!(report())
      outside = Path.join(Path.dirname(dir), "0123456789abcdef.json")
      File.write!(outside, "{}")

      for id <- ["../0123456789abcdef", outside, "", "0123456789abcdef\n"] do
        assert {:error, :not_found} = Drafts.load(id)
        Drafts.delete(id)
      end

      assert File.exists?(outside)
    end

    test "a client cannot fill the disk, and is told when a draft was not kept", %{drafts: dir} do
      for n <- 1..100, do: save!(report(%{title: "t#{n}"}))
      result = from_door(%{"repo" => "o/r", "title" => "One too many", "body" => "b"})

      refute result["draft_id"]
      assert result["detail"] =~ "not kept (100 drafts are already waiting)"
      assert length(File.ls!(dir)) == 100

      assert {:error, "it is too large"} =
               Drafts.save(report(%{body: String.duplicate("x", 1_000_001)}), [])
    end

    test "other platforms are drafted as before, and not kept", %{drafts: dir} do
      result =
        from_door(%{
          "repo" => "p",
          "title" => "t",
          "body" => "b",
          "platforms" => ["bugzilla"]
        })

      assert %{"status" => "drafted_needs_human_consent"} = result
      assert result["detail"] =~ "feedback-o-tron submit"
      refute File.exists?(dir)
    end

    test "the list names each draft and hides nothing in a title" do
      draft = save!(report(%{title: "a\e[2Kb"}))
      out = capture_io(fn -> assert {:halt, 0} = CLI.run(["review"]) end)
      assert out =~ ~S(a\u{1B}[2Kb)
      assert out =~ draft.id
    end
  end
end
