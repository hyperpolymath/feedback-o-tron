# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Handoff do
  @moduledoc """
  Hands a reviewed draft to the person's own browser, for them to file.

  GitHub opens its new-issue page already filled in from a link, so this needs
  no token and the person presses the button. But opening the link is a request
  that carries the whole report: **GitHub has the text before anybody presses
  Submit**. Opening is therefore treated as sending, and takes the same one-time
  capability from `FeedbackATron.Consent`, bound to the same text.

  Where the draft answers an issue form, the link names the form and fills in its
  text fields. GitHub documents that for text fields only, so a choice from a list
  is left for the person to make: `by_hand/1`. A plain draft is put in the body of
  a blank issue, and some repositories do not take blank issues.

  Labels are left out of the link. GitHub answers "404 Not Found" to a link that
  asks for something the person may not do, and most reporters may not set them.

  The link is an argument of the program that opens the browser, so other
  accounts on this machine can see it in the process list for a moment.
  """

  alias FeedbackATron.{Consent, Drafts}

  # Measured on 25/12/2026: github.com answered a link with an 8,000 character
  # body and refused one of 9,000 with "414 URI Too Long".
  @max_link 8_000

  @doc "The new-issue page with the report filled in."
  @spec link(Drafts.t()) :: {:ok, String.t()} | {:error, :too_long | :bad_repo}
  def link(draft) do
    with {:ok, page} <- new_issue(draft) do
      link = page <> "?" <> URI.encode_query([{"title", draft.title} | contents(draft)])
      if byte_size(link) <= @max_link, do: {:ok, link}, else: {:error, :too_long}
    end
  end

  # Names GitHub gives a meaning of its own; a field may not stand in for them.
  @reserved ~w(title body template labels milestone assignees projects type)

  @doc "The answers that the link leaves out."
  @spec by_hand(Drafts.t()) :: [Drafts.field()]
  def by_hand(draft), do: Enum.reject(draft.fields, &(in_link?(&1) or &1.value in [nil, "", []]))

  defp in_link?(field) do
    field.fillable and field.id not in @reserved and field.value not in [nil, "", []]
  end

  defp contents(%{template: nil, body: body}), do: [{"body", body}]

  defp contents(%{template: template, fields: fields}) do
    answers = for field <- fields, in_link?(field), do: {field.id, field.value}
    [{"template", template} | answers]
  end

  @doc "The same page with nothing filled in. Its address says only which form it is."
  @spec blank_page(Drafts.t()) :: {:ok, String.t()} | {:error, :bad_repo}
  def blank_page(draft) do
    with {:ok, page} <- new_issue(draft) do
      if draft.template,
        do: {:ok, page <> "?" <> URI.encode_query(template: draft.template)},
        else: {:ok, page}
    end
  end

  defp new_issue(%{repo: repo}) do
    # The repository comes from the assistant and becomes part of an address.
    # Anything but owner/name could lead to another page.
    if repo =~ ~r/\A[A-Za-z0-9][A-Za-z0-9-]*\/[A-Za-z0-9._-]+\z/ and
         Path.basename(repo) not in [".", ".."],
       do: {:ok, "https://github.com/#{repo}/issues/new"},
       else: {:error, :bad_repo}
  end

  @doc "A capability to open exactly this link. Only for the terminal, after a typed y."
  @spec approve(Drafts.t()) :: {:ok, Consent.token()} | {:error, atom()}
  def approve(draft) do
    with {:ok, link} <- link(draft), do: Consent.issue(draft, consent_opts(link))
  end

  @doc """
  Open the filled-in page, if `token` was issued for exactly this draft.

  `{:error, {:not_opened, link}}` means there was consent but no browser.
  """
  @spec open(Drafts.t(), term(), (String.t() -> :ok | :error)) ::
          :ok | {:error, atom() | {:not_opened, String.t()}}
  def open(draft, token, browser \\ &open_browser/1) do
    with {:ok, link} <- link(draft),
         :ok <- Consent.redeem(token, draft, consent_opts(link)) do
      with :error <- browser.(link), do: {:error, {:not_opened, link}}
    end
  end

  # The link is part of the digest, so a yes to opening a page is not a yes to
  # filing with a token, nor the other way round.
  defp consent_opts(link), do: [platforms: [:github], handoff_link: link]

  defp open_browser(link) do
    case Enum.find_value(["xdg-open", "open", "wslview"], &System.find_executable/1) do
      nil ->
        :error

      program ->
        # Some of these return only when the browser is closed. Still running
        # after a few seconds means that it opened.
        task = Task.async(fn -> System.cmd(program, [link], stderr_to_stdout: true) end)

        case Task.yield(task, 5_000) do
          {:ok, {_output, status}} when status != 0 -> :error
          _ -> :ok
        end
    end
  end
end
