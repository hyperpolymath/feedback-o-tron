# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Review do
  @moduledoc """
  `feedback-o-tron review`: a person reads a draft and files it themselves.

  The draft is read once. What is printed, what the link carries and what is
  written out for pasting all come from that one copy, so a file that changes
  while the person is reading changes nothing.
  """

  alias FeedbackATron.{AuditLog, CLI, Deduplicator, Drafts, Handoff}

  @doc "List the drafts that are waiting."
  @spec list() :: {:halt, 0}
  def list do
    case Drafts.list() do
      [] ->
        IO.puts("No drafts are waiting.")

      drafts ->
        for draft <- drafts,
            do: IO.puts("#{draft.id}  #{CLI.one_line(draft.repo)}  #{CLI.one_line(draft.title)}")

        IO.puts("\nRead one with: feedback-o-tron review ID")
    end

    {:halt, 0}
  end

  @doc "Delete a draft."
  @spec discard(String.t()) :: {:halt, 0}
  def discard(id) do
    Drafts.delete(id)
    IO.puts("Draft #{CLI.one_line(id)} is gone.")
    {:halt, 0}
  end

  @doc """
  Show a draft, ask, and hand it over.

  `opts` replaces the person (`:ask`) and the browser (`:browser`) in tests.
  """
  @spec run(String.t(), keyword()) :: {:halt, 0 | 1 | 3}
  def run(id, opts \\ []) do
    with {:ok, draft} <- Drafts.load(id),
         {:ok, page} <- Handoff.blank_page(draft) do
      IO.puts(preview(draft))
      warn_if_sent(draft)

      if opts[:ask] || CLI.stdin_tty?() do
        ask = Keyword.get(opts, :ask, &IO.gets/1)
        browser = Keyword.take(opts, [:browser])
        choose(draft, page, ask, browser)
      else
        IO.puts(:stderr, "feedback-o-tron: stdin is not a terminal; nothing was opened.")
        {:halt, 3}
      end
    else
      {:error, reason} ->
        IO.puts(:stderr, "Error: " <> explain(reason, id))
        {:halt, 1}
    end
  end

  @doc false
  @spec preview(Drafts.t()) :: String.t()
  def preview(draft) do
    labels = Enum.join(draft.labels, ", ")

    """
    Draft #{draft.id}, written by an assistant. Nothing has left this machine.

    Repository:   #{CLI.one_line(draft.repo)}
    Title:        #{CLI.one_line(draft.title)}
    Labels:       #{if labels == "", do: "(none)", else: CLI.one_line(labels) <> " (not filled in for you)"}
    Issue form:   #{if draft.template, do: CLI.one_line(draft.template), else: "(none)"}
    Body:
    #{CLI.indent(draft.body)}
    """
  end

  defp explain(:not_found, id),
    do: "there is no draft #{CLI.one_line(id)}; `feedback-o-tron review` lists them"

  defp explain(:changed, _id),
    do: "that draft was changed after it was made; ask the assistant to draft it again"

  defp explain(:bad_repo, _id), do: "the draft does not name a GitHub repository (owner/name)"

  defp warn_if_sent(draft) do
    case Deduplicator.check(draft, :github) do
      {:ok, :unique} -> :ok
      {:duplicate, sent} -> IO.puts("You already filed this report: #{sent.result[:url]}\n")
      {:similar, _} -> IO.puts("You already filed a report there with a similar title.\n")
    end
  end

  defp choose(draft, page, ask, browser) do
    case Handoff.link(draft) do
      {:ok, _link} ->
        IO.puts("Opening GitHub's page gives GitHub this text, even if you never press Submit.")

        case answer(ask, "Open it filled in (y), copy it yourself (p), or stop (N)? ") do
          yes when yes in ["y", "yes"] -> open(draft, page, ask, browser)
          "p" -> paste(draft, page, ask)
          _ -> stop()
        end

      {:error, :too_long} ->
        IO.puts("This report is too long for a link, so GitHub's page cannot be filled in.")

        case answer(ask, "Copy it yourself (p), or stop (N)? ") do
          "p" -> paste(draft, page, ask)
          _ -> stop()
        end
    end
  end

  defp open(draft, page, ask, browser) do
    {:ok, token} = Handoff.approve(draft)

    result =
      case browser do
        [browser: open_with] -> Handoff.open(draft, token, open_with)
        [] -> Handoff.open(draft, token)
      end

    case result do
      :ok ->
        record(:submission_attempt, draft, %{handed_over: "link opened"})
        IO.puts("\nOpened in your browser. Check it there, then press Submit yourself.")

      {:error, {:not_opened, link}} ->
        record(:submission_attempt, draft, %{handed_over: "link printed"})
        IO.puts("\nNo browser could be opened. Open this address yourself:\n\n#{link}")
    end

    for field <- Handoff.by_hand(draft), value <- List.wrap(field.value) do
      IO.puts("Choose this one on the page: #{CLI.one_line(field.label)}: #{CLI.one_line(value)}")
    end

    if is_nil(draft.template),
      do: IO.puts("If the page comes up empty, run this again, choose p, and paste into: #{page}")

    filed(draft, ask)
  end

  defp paste(draft, page, ask) do
    case Drafts.export_body(draft) do
      {:ok, path} ->
        record(:submission_attempt, draft, %{handed_over: "written to a private file"})
        IO.puts("\nThe text is in #{path}\nPaste it into #{page}")

        if draft.template,
          do: IO.puts("That page is a form: copy each answer from under its ### heading.")

        filed(draft, ask)

      {:error, reason} ->
        IO.puts(:stderr, "Error: could not write the text: #{:file.format_error(reason)}")
        {:halt, 1}
    end
  end

  # The tool cannot see what happens in the browser, so the person says.
  defp filed(draft, ask) do
    address = ask.("\nOnce it is filed, paste its address here (Enter: not yet): ")
    address = if is_binary(address), do: String.trim(address), else: ""

    cond do
      address == "" ->
        IO.puts("The draft is kept for 14 days. To forget it now: " <> discard_command(draft))

      issue_in?(address, draft.repo) ->
        Deduplicator.record(draft, :github, %{platform: :github, url: address})
        record(:submission_success, draft, %{url: address})
        Drafts.delete(draft.id)
        IO.puts("Noted. The draft is gone, and the same report will be recognised next time.")

      true ->
        IO.puts("That is not an issue in #{draft.repo}, so the draft is kept.")
    end

    {:halt, 0}
  end

  defp discard_command(draft), do: "feedback-o-tron review #{draft.id} --discard"

  defp issue_in?(address, repo) do
    prefix = "https://github.com/#{repo}/issues/"

    String.starts_with?(String.downcase(address), String.downcase(prefix)) and
      String.slice(address, String.length(prefix)..-1//1) =~ ~r/\A\d+\z/
  end

  defp stop do
    IO.puts(:stderr, "Nothing was opened. The draft is kept.")
    {:halt, 3}
  end

  defp answer(ask, prompt) do
    case ask.(prompt) do
      text when is_binary(text) -> text |> String.trim() |> String.downcase()
      _ -> ""
    end
  end

  # Flushed, because the CLI stops the VM when this command ends.
  defp record(event, draft, details) do
    AuditLog.log(event, Map.put(details, :issue, AuditLog.describe_report(draft)))
    AuditLog.flush()
  end
end
