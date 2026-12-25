# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Submitter do
  @moduledoc """
  Automated feedback/issue submission across multiple platforms.

  Supports:
  - GitHub Issues (via gh CLI or API)
  - GitLab Issues (via glab CLI or API)
  - Bitbucket Issues (via API)
  - Codeberg Issues (via API - Gitea compatible)
  - Email (for non-git platforms)
  - Discussion forums (via API where available)

  Features:
  - Credential rotation to avoid rate limits
  - Template-based issue formatting
  - Deduplication via semantic matching
  - Dry-run mode for verification
  - Audit logging
  """

  use GenServer
  require Logger

  alias FeedbackATron.{
    Channel,
    Consent,
    Credentials,
    Deduplicator,
    Drafts,
    AuditLog,
    RateLimiter,
    Retry
  }

  alias FeedbackATron.Synthesis.{FormRenderer, FormValidator, TemplateFetcher}

  # Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Submit feedback/issue to specified platform(s).

  ## Options
  - `:platforms` - list of platforms to submit to (default: [:github])
  - `:dry_run` - if true, don't actually submit (default: false)
  - `:consent` - a one-time consent capability from `FeedbackATron.Consent`,
    minted when, and only when, a person read the whole payload at a terminal
    and typed y. It is bound to that exact report and to the destinations it
    was confirmed for, so it cannot be replayed, guessed or spent on
    something else. Anything else (including its absence, and including the
    bare atom `:human_confirmed`, which any caller could once construct)
    means the report is drafted and never sent. See `FeedbackATron.Consent`
    and `FeedbackATron.CLI`.
  - `:template` - template name for formatting
  - `:dedupe` - check for existing similar issues (default: true)
  - `:labels` - list of labels to apply

  ## Examples

      FeedbackATron.Submitter.submit(%{
        title: "SEP: DNS-Based MCP Server Verification",
        body: "...",
        repo: "modelcontextprotocol/modelcontextprotocol"
      }, platforms: [:github])
  """
  def submit(issue, opts \\ []) do
    GenServer.call(__MODULE__, {:submit, issue, opts}, :timer.minutes(2))
  end

  @doc """
  Submit to multiple repos/platforms in batch.
  """
  def submit_batch(issues, opts \\ []) do
    GenServer.call(__MODULE__, {:submit_batch, issues, opts}, :timer.minutes(10))
  end

  @doc """
  Check submission status.
  """
  def status(submission_id) do
    GenServer.call(__MODULE__, {:status, submission_id})
  end

  # Server callbacks

  @impl true
  def init(opts) do
    # No credentials here. Resolving them at boot shelled out to `gh` before
    # any request existed, let alone a consent; see the submit path below.
    state = %{
      submissions: %{},
      rate_limits: %{},
      opts: opts
    }

    {:ok, state}
  end

  @impl true
  def handle_call({:submit, issue, opts}, _from, state) do
    # SP1b pre-ledger rule, settled before anything else touches the payload.
    #
    # Nothing leaves this machine unless a person saw the whole payload and
    # typed y. That yes is not a claim the caller makes — it is a capability
    # minted by FeedbackATron.Consent at the terminal, bound to this exact
    # report and to the destinations it was confirmed for (see that module).
    #
    # Consent is checked against the report *as handed to us*, before
    # maybe_apply_template/1 can rewrite the body: the person confirmed what
    # they were shown, and the capability covers that, not a re-rendered
    # version of it. Checking here also means the capability is spent even
    # when the template step subsequently fails, so a failed send can never
    # leave a live capability behind.
    #
    # Every other caller — the MCP door, the HTTP door, and any batch — lands
    # in the drafted clause by construction: there is no value they can put
    # in `opts` that `Consent.redeem/3` will accept.
    consented = consents_to?(issue, opts)

    case maybe_apply_template(issue) do
      {:error, reason} ->
        {:reply, {:error, reason}, state}

      {:ok, issue} ->
        platforms = Keyword.get(opts, :platforms, [:github])
        dry_run = Keyword.get(opts, :dry_run, false)
        dedupe = Keyword.get(opts, :dedupe, true)

        results =
          platforms
          |> Enum.map(fn platform ->
            # Per platform, so that filing on the first of several does not
            # make the report a duplicate on the rest.
            with :ok <- Channel.built(platform),
                 :ok <- RateLimiter.check(platform),
                 # A consented send is checked in send_report/3 instead, once
                 # the credential says which server, room or list it goes to.
                 :ok <- maybe_dedupe(dedupe and (dry_run or not consented), platform, issue) do
              # A dry run is a preview: it still passes rate-limit and dedup
              # checks above, but must not require credentials.
              cond do
                dry_run ->
                  {:ok, %{platform: platform, status: :dry_run, would_submit: issue}}

                # Fail closed. A drafted report is a real, dedup-checked report
                # that simply has not been sent, and never will be from here.
                # It is deliberately NOT :dry_run: a caller that asked for a
                # real send must not be told "dry run" and retry.
                not consented ->
                  {:ok,
                   %{
                     platform: platform,
                     status: :drafted_needs_human_consent,
                     would_submit: issue,
                     draft: keep_draft(platform, issue, opts)
                   }}

                true ->
                  # Resolve the credential here, on the only path a person has
                  # consented to, and nowhere earlier. init/1 used to resolve it
                  # at application boot, which (a) shelled out to `gh` before
                  # there was a request to authenticate, (b) held the token in
                  # long-lived GenServer state, readable by :sys.get_state and
                  # by any crash dump, and (c) went stale the moment the person
                  # re-authenticated. Synthesis.TemplateFetcher and
                  # Synthesis.Research already resolve at the point of use.
                  send_report(platform, issue, opts)
              end
            end
          end)

        submission_id = generate_id()

        new_state =
          put_in(state.submissions[submission_id], %{
            issue: issue,
            results: results,
            submitted_at: DateTime.utc_now()
          })

        AuditLog.log(:submission, %{
          id: submission_id,
          issue: AuditLog.describe_report(issue),
          results: Enum.map(results, &audit_result/1)
        })

        # The CLI halts the VM as soon as it gets this reply.
        AuditLog.flush()

        {:reply, {:ok, submission_id, results}, new_state}
    end
  end

  @impl true
  def handle_call({:submit_batch, issues, opts}, _from, state) do
    results =
      Enum.map(issues, fn issue ->
        # handle_call({:submit, ...}) returns a GenServer {:reply, payload, state}
        # 3-tuple; destructure the reply payload, not a bare {:ok, id, result}.
        case handle_call({:submit, issue, opts}, nil, state) do
          {:reply, {:ok, id, result}, _new_state} -> {id, result}
          {:reply, {:error, reason}, _new_state} -> {:error, reason}
        end
      end)

    {:reply, {:ok, results}, state}
  end

  @impl true
  def handle_call({:status, submission_id}, _from, state) do
    result = Map.get(state.submissions, submission_id, :not_found)
    {:reply, result, state}
  end

  # `feedback-o-tron review` can hand over GitHub drafts only.
  defp keep_draft(:github, issue, opts) do
    case Drafts.save(issue, Keyword.get(opts, :labels, [])) do
      {:ok, draft} -> {:kept, draft.id}
      {:error, reason} -> {:not_kept, reason}
    end
  end

  defp keep_draft(platform, _issue, _opts),
    do: {:not_kept, "only GitHub drafts are, not #{platform}"}

  # Platform-specific submission — delegates to Channel behaviour modules.
  #
  # One person's yes covers one report, so only an attempt the platform
  # demonstrably never took is repeated (see Retry.not_received?/1).
  defp send_report(platform, issue, opts) do
    with {:ok, cred} <- Credentials.get(Credentials.load(), platform),
         {:ok, channel} <- find_channel(platform),
         :ok <- check_creds(channel, platform, cred),
         destination = Channel.destination(platform, cred),
         :ok <- maybe_dedupe(Keyword.get(opts, :dedupe, true), platform, issue, destination),
         {:ok, result} <- send_once(platform, channel, issue, cred, opts) do
      # Record only real successes: never dry runs (which never get here),
      # never errors. Recording feeds the deduplicator so recurring themes are
      # recognized as recurring.
      remember(platform, issue, result, destination)
      {:ok, result}
    end
  end

  defp send_once(platform, channel, issue, cred, opts) do
    Retry.with_backoff(
      fn -> guarded(platform, fn -> channel.submit(issue, cred, opts) end) end,
      retryable?: &Retry.not_received?/1
    )
  end

  defp find_channel(platform) do
    with {:error, reason} <- Channel.get(platform) do
      {:error, %{platform: platform, error: reason}}
    end
  end

  # Every channel states what it needs, including that its URL is HTTPS.
  defp check_creds(channel, platform, cred) do
    with {:error, reason} <- channel.validate_creds(cred) do
      {:error, %{platform: platform, error: reason}}
    end
  end

  # A crash in one channel must not take down this process, and with it the
  # results already obtained from the others. Only the kind of failure is
  # reported: exception messages quote the terms involved, and here those
  # include the credential.
  defp guarded(platform, fun) do
    fun.()
  rescue
    exception ->
      {:error, %{platform: platform, error: {:channel_crashed, exception.__struct__}}}
  catch
    kind, _reason ->
      {:error, %{platform: platform, error: {:channel_crashed, kind}}}
  end

  # The report is out; failing to note that locally does not undo it.
  defp remember(platform, issue, result, destination) do
    RateLimiter.record(platform)
    Deduplicator.record(issue, platform, result, destination)
  catch
    :exit, _ ->
      Logger.warning("#{platform}: sent, but the local history could not be updated")
  end

  defp audit_result({:ok, %{platform: platform, url: url}}),
    do: %{platform: platform, status: :sent, url: url}

  # No :would_submit here: that is the whole report.
  defp audit_result({:ok, %{platform: platform, status: status}}),
    do: %{platform: platform, status: status}

  defp audit_result({:error, {kind, _matches}}) when kind in [:duplicate_found, :similar_found],
    do: %{status: kind}

  defp audit_result({:error, reason}),
    do: %{status: :error, error: reason |> inspect() |> String.slice(0, 500)}

  # Helpers

  # Consent is proven, never asserted. `Consent.redeem/3` is the only way past
  # this line, and it answers :ok only for a capability this process cannot
  # have minted itself, that has not been spent, that has not expired, and
  # that was bound to this exact payload. Everything else drafts — including
  # the bare `:human_confirmed` atom, which used to be enough.
  defp consents_to?(issue, opts) do
    Consent.redeem(Keyword.get(opts, :consent), issue, opts) == :ok
  end

  # Template-shaped submissions: when the caller supplies template_data,
  # fetch the repo's issue-form schema, validate the answers against it
  # (fail closed if the form cannot be fetched), and render the validated
  # answers as the issue body. Doctrine: shaped for the receiver — their
  # template, their taxonomy, only what is needed.
  defp maybe_apply_template(issue) do
    case Map.get(issue, :template_data) do
      nil ->
        {:ok, issue}

      template_data ->
        template_file = Map.get(issue, :template) || "bug.yml"
        apply_template(issue, template_file, template_data)
    end
  end

  defp apply_template(issue, template_file, template_data) do
    case TemplateFetcher.fetch_form(issue.repo, template_file) do
      {:error, why} ->
        log_template_attempt(issue, template_file, false, %{error: inspect(why)})
        {:error, {:template_unavailable, why}}

      {:ok, form} ->
        case FormValidator.validate(form, template_data) do
          {:error, violations} ->
            # Without :detail, which quotes the person's answers.
            log_template_attempt(issue, template_file, false, %{
              violations: Enum.map(violations, &Map.take(&1, [:field, :error]))
            })

            {:error, {:schema_violation, violations}}

          :ok ->
            log_template_attempt(issue, template_file, true, %{})

            {:ok,
             issue
             |> Map.put(:body, FormRenderer.render(form, template_data))
             |> Map.put(:form, %{template: template_file, fields: answers(form, template_data)})}
        end
    end
  end

  # The answers one by one, for a link that fills in the form itself.
  defp answers(form, template_data) do
    for %{type: type} = field <- form.fields,
        type != :markdown,
        value = template_data[field.id],
        value not in [nil, "", []] do
      %{
        id: field.id,
        label: field.label,
        fillable: type in [:input, :textarea],
        value: if(is_list(value), do: Enum.join(value, "\n"), else: value)
      }
    end
  end

  defp log_template_attempt(issue, template_file, schema_validated, extra) do
    AuditLog.log(
      :submission_attempt,
      Map.merge(
        %{
          repo: Map.get(issue, :repo),
          title: Map.get(issue, :title),
          template: template_file,
          schema_validated: schema_validated
        },
        extra
      )
    )
  end

  defp maybe_dedupe(check?, platform, issue, destination \\ nil)
  defp maybe_dedupe(false, _platform, _issue, _destination), do: :ok

  defp maybe_dedupe(true, platform, issue, destination) do
    case Deduplicator.check(issue, platform, destination) do
      {:ok, :unique} -> :ok
      {:duplicate, existing} -> {:error, {:duplicate_found, existing}}
      {:similar, matches} -> {:error, {:similar_found, matches}}
    end
  end

  defp generate_id do
    :crypto.strong_rand_bytes(8) |> Base.url_encode64(padding: false)
  end
end
