# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.MCP.Tools.SubmitFeedback do
  @moduledoc """
  MCP tool for submitting feedback/issues from Claude Code.

  This allows Claude to automatically submit issues, proposals,
  and feedback to configured platforms.
  """

  use ElixirMcpServer.Tool

  alias FeedbackATron.{Params, Submitter}
  require Logger

  # SP1b pre-ledger rule: this door never sends. Consent is a person typing y
  # at a terminal after reading the whole payload; it cannot be asserted over
  # the wire, so every report filed through here comes back drafted.
  @needs_consent_detail "This door never sends. The report was drafted and checked for duplicates, but filing it requires a person: run `feedback-o-tron submit ...` at a terminal, read the whole payload, and type y."

  @impl true
  def name, do: "submit_feedback"

  @impl true
  def description do
    """
    Submit feedback, bug reports, or proposals to configured platforms.

    Supports GitHub, GitLab, Bitbucket, Codeberg and Bugzilla.
    Can submit to multiple platforms simultaneously.
    Includes deduplication to avoid creating duplicate issues.

    This door drafts and dedup-checks; it never files. Nothing leaves the
    machine until a person runs `feedback-o-tron submit ...` at a terminal,
    reads the whole payload and types y. There is no way to assert that
    consent from here.

    Recommended interactive loop:
    1. research_feedback — check for duplicates and discover the repo's templates
    2. synthesize_feedback — shape the raw feedback into a template-fitting draft
    3. Resolve any open_questions with your user
    4. submit_feedback — draft the report with template + template_data
    """
  end

  @impl true
  def input_schema do
    %{
      type: "object",
      properties: %{
        title: %{
          type: "string",
          description: "Issue/feedback title"
        },
        body: %{
          type: "string",
          description: "Issue/feedback body (markdown supported)"
        },
        repo: %{
          type: "string",
          description: "Target repository (owner/repo format)"
        },
        platforms: %{
          type: "array",
          items: %{
            type: "string",
            enum: ["github", "gitlab", "bitbucket", "codeberg", "bugzilla"]
          },
          description: "Platforms to submit to (default: github)"
        },
        labels: %{
          type: "array",
          items: %{type: "string"},
          description: "Labels to apply (platform-dependent)"
        },
        skip_dedupe: %{
          type: "boolean",
          description: "If true, skip duplicate checking"
        },
        template: %{
          type: "string",
          description: "Issue-form template file this submission answers (e.g. bug.yml)"
        },
        template_data: %{
          type: "object",
          description:
            "Map of template field id -> answer; validated against the fetched form schema and rendered as the issue body"
        }
      },
      required: ["title", "body", "repo"]
    }
  end

  @impl true
  def execute(params, _context) do
    issue = %{
      title: params["title"],
      body: params["body"],
      repo: params["repo"],
      template: params["template"],
      template_data: params["template_data"]
    }

    # Deliberately a fixed whitelist, and deliberately without :dry_run or
    # :consent. A client cannot put anything into these opts that the Submitter
    # would read as a person's yes.
    opts = [
      platforms: Params.parse_platforms(params["platforms"]),
      labels: params["labels"] || [],
      dedupe: not (params["skip_dedupe"] || false)
    ]

    case Submitter.submit(issue, opts) do
      {:ok, submission_id, results} ->
        formatted = format_results(submission_id, results)
        text = format_text(formatted)
        {:ok, [%{type: "text", text: text}]}

      {:error, reason} ->
        Logger.error("MCP submit_feedback failed: #{inspect(reason)}")
        {:error, reason}
    end
  rescue
    exception ->
      Logger.error("MCP submit_feedback exception: #{Exception.message(exception)}")
      {:error, exception}
  end

  defp format_results(submission_id, results) do
    formatted =
      Enum.map(results, fn
        {:ok, %{platform: platform, url: url}} ->
          %{platform: platform, status: "success", url: url}

        {:ok, %{platform: platform, status: :dry_run, would_submit: issue}} ->
          %{platform: platform, status: "dry_run", title: issue.title}

        {:ok, %{platform: platform, status: :drafted_needs_human_consent, would_submit: issue}} ->
          %{
            platform: platform,
            status: "drafted_needs_human_consent",
            title: issue.title,
            detail: @needs_consent_detail
          }

        {:error, %{platform: platform, error: error}} ->
          %{platform: platform, status: "error", error: Params.error_text(error)}

        {:error, {:duplicate_found, similar}} ->
          %{status: "skipped", reason: "duplicate", similar_issues: similar}

        {:error, {:similar_found, matches}} ->
          %{status: "skipped", reason: "similar_found", similar_issues: matches}

        {:error, other} ->
          %{status: "error", error: inspect(other)}
      end)

    %{
      submission_id: submission_id,
      results: formatted,
      summary: summarize(formatted)
    }
  end

  defp summarize(results) do
    success = Enum.count(results, &(&1.status == "success"))
    errors = Enum.count(results, &(&1.status == "error"))
    skipped = Enum.count(results, &(&1.status == "skipped"))
    dry_run = Enum.count(results, &(&1.status == "dry_run"))
    needs_consent = Enum.count(results, &(&1.status == "drafted_needs_human_consent"))

    "Submitted: #{success}, Errors: #{errors}, Skipped: #{skipped}, " <>
      "Dry run: #{dry_run}, Needs consent: #{needs_consent}"
  end

  defp format_text(payload) do
    json = Jason.encode!(payload)
    "#{payload.summary}\n\n#{json}"
  end
end
