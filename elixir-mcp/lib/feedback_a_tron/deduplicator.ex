# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Deduplicator do
  @moduledoc """
  Prevents duplicate issue submissions across platforms.

  Uses multiple strategies:
  - Exact match: Same title and body hash
  - Fuzzy match: Similar titles (Levenshtein distance)
  - Semantic match: Key phrase extraction and comparison
  - Per-destination tracking: the same report to another repository or
    platform is not a duplicate; the same report to the same place is

  History is kept in `submissions.jsonl` in `FeedbackATron.StateDir`. Sending
  happens only from `feedback-o-tron submit`, a process that exits straight
  afterwards, so a history held only in memory never prevented a second send.
  The file holds the title, destination, URL and a truncated hash of each sent
  report, never its body. A long-running `serve` re-reads it when it changes.
  """

  use GenServer
  require Logger

  alias FeedbackATron.{Channel, StateDir, TextSimilarity}

  @similarity_threshold 0.85
  @ets_table :feedback_submissions
  @history_file "submissions.jsonl"

  # `records` is newest first. `file_size` is the size of the history file as
  # last read or written here; a different size means another process sent
  # something.
  defstruct records: [], file: nil, file_size: 0

  # Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Check if an issue is a duplicate.

  Returns:
  - `{:ok, :unique}` - No duplicates found
  - `{:duplicate, existing}` - Exact duplicate found
  - `{:similar, matches}` - Similar issues found (user should confirm)

  Only reports sent to the same place count. Pass `platform` to look at that
  platform alone, and `destination` (`FeedbackATron.Channel.destination/2`) to
  look at that server, room or list alone. Whatever is not given, or was not
  recorded, matches anything.
  """
  def check(issue, platform \\ nil, destination \\ nil) do
    GenServer.call(__MODULE__, {:check, issue, platform, destination})
  end

  @doc """
  Record a successful submission. Returns once it is on disk.
  """
  def record(issue, platform, result, destination \\ nil) do
    GenServer.call(__MODULE__, {:record, issue, platform, result, destination})
  end

  @doc """
  Get submission history for an issue.
  """
  def get_history(issue_hash) do
    GenServer.call(__MODULE__, {:get_history, issue_hash})
  end

  @doc """
  Forget the history held in memory (for testing). The file is not touched.
  """
  def clear do
    GenServer.call(__MODULE__, :clear)
  end

  @doc """
  Get statistics about submissions.
  """
  def stats do
    GenServer.call(__MODULE__, :stats)
  end

  # Server Implementation

  @impl true
  def init(opts) do
    # Create ETS table for fast lookups
    :ets.new(@ets_table, [:named_table, :set, :public, read_concurrency: true])

    dir = StateDir.ensure!(Keyword.get(opts, :state_dir, StateDir.configured()))
    {:ok, refresh(%__MODULE__{file: Path.join(dir, @history_file)})}
  end

  @impl true
  def handle_call({:check, issue, platform, destination}, _from, state) do
    state = refresh(state)
    title = issue[:title] || issue["title"] || ""
    body = issue[:body] || issue["body"] || ""

    place = %{
      repo: issue[:repo] || issue["repo"],
      platform: platform,
      destination: destination
    }

    hash = compute_hash(title, body)
    candidates = Enum.filter(state.records, &same_place?(&1, place))

    result =
      case Enum.find(candidates, &(&1.hash == hash)) do
        nil ->
          case find_similar_titles(title, candidates) do
            [] -> {:ok, :unique}
            similar -> {:similar, similar}
          end

        existing ->
          {:duplicate, existing}
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:record, issue, platform, result, destination}, _from, state) do
    state = refresh(state)
    title = issue[:title] || issue["title"] || ""
    body = issue[:body] || issue["body"] || ""

    submission = %{
      hash: compute_hash(title, body),
      title: title,
      repo: issue[:repo] || issue["repo"],
      platform: platform,
      destination: destination,
      result: result,
      submitted_at: DateTime.utc_now()
    }

    remember_in_ets(submission)
    state = append_to_file(state, submission)
    Logger.info("Recorded submission: #{platform} - #{truncate(title, 50)}")

    {:reply, :ok, %{state | records: [submission | state.records]}}
  end

  @impl true
  def handle_call({:get_history, issue_hash}, _from, state) do
    state = refresh(state)

    history =
      case :ets.lookup(@ets_table, issue_hash) do
        [{^issue_hash, data}] -> data
        [] -> nil
      end

    {:reply, history, state}
  end

  @impl true
  def handle_call(:clear, _from, state) do
    :ets.delete_all_objects(@ets_table)
    {:reply, :ok, %__MODULE__{file: state.file, file_size: file_size(state.file)}}
  end

  @impl true
  def handle_call(:stats, _from, state) do
    state = refresh(state)
    unique_hashes = state.records |> Enum.uniq_by(& &1.hash) |> length()

    unique_titles =
      state.records |> Enum.uniq_by(&TextSimilarity.normalize_title(&1.title)) |> length()

    stats = %{
      total_submissions: unique_hashes,
      unique_titles: unique_titles,
      unique_hashes: unique_hashes,
      ets_size: :ets.info(@ets_table, :size)
    }

    {:reply, stats, state}
  end

  # Private functions

  # What either side does not know matches anything: better a needless question
  # than a second report.
  defp same_place?(record, place) do
    Enum.all?(place, fn {key, wanted} ->
      known = Map.get(record, key)
      is_nil(wanted) or is_nil(known) or same?(key, known, wanted)
    end)
  end

  # Forges ignore case in owner/repo. Room ids, list ids and paths do not, and
  # Channel.location/1 has already dealt with host names.
  defp same?(:repo, known, wanted), do: normalize_repo(known) == normalize_repo(wanted)
  defp same?(_key, known, wanted), do: known == wanted

  defp normalize_repo(repo), do: repo |> to_string() |> String.trim() |> String.downcase()

  defp remember_in_ets(%{hash: hash, platform: platform} = submission) do
    existing =
      case :ets.lookup(@ets_table, hash) do
        [{^hash, data}] -> data
        [] -> %{platforms: [], submissions: []}
      end

    updated = %{
      platforms: [platform | existing.platforms] |> Enum.uniq(),
      submissions: [submission | existing.submissions]
    }

    :ets.insert(@ets_table, {hash, updated})
  end

  # --- history file ---

  defp refresh(state) do
    case file_size(state.file) do
      size when size == state.file_size -> state
      size -> load(state, size)
    end
  end

  defp load(state, size) do
    records =
      case File.read(state.file) do
        {:ok, content} ->
          content |> String.split("\n", trim: true) |> Enum.flat_map(&decode_record/1)

        {:error, _} ->
          []
      end

    :ets.delete_all_objects(@ets_table)
    Enum.each(records, &remember_in_ets/1)
    %{state | records: Enum.reverse(records), file_size: size}
  end

  # A report that was sent stays sent even if it cannot be written down, so a
  # write failure is said out loud and is not an error of the submission.
  defp append_to_file(state, submission) do
    line =
      Jason.encode!(%{
        hash: submission.hash,
        title: submission.title,
        repo: submission.repo,
        platform: submission.platform,
        destination: submission.destination,
        url: is_map(submission.result) && Map.get(submission.result, :url),
        submitted_at: submission.submitted_at
      })

    with {:ok, handle} <- StateDir.open_append(state.file),
         :ok <- IO.write(handle, line <> "\n"),
         :ok <- File.close(handle) do
      %{state | file_size: file_size(state.file)}
    else
      {:error, reason} ->
        Logger.warning(
          "could not write #{state.file} (#{inspect(reason)}); " <>
            "a later run will not recognise this report as already sent"
        )

        state
    end
  end

  # An unreadable line costs that line, never the rest of the history.
  defp decode_record(line) do
    with {:ok, %{"hash" => hash, "title" => title, "platform" => name} = entry}
         when is_binary(hash) and is_binary(title) <- Jason.decode(line),
         {:ok, platform} <- Channel.platform_from_string(name),
         {:ok, at, _offset} <- DateTime.from_iso8601(entry["submitted_at"] || "") do
      url = if is_binary(entry["url"]), do: entry["url"]

      [
        %{
          hash: hash,
          title: title,
          repo: entry["repo"],
          platform: platform,
          destination: entry["destination"],
          result: %{platform: platform, url: url},
          submitted_at: at
        }
      ]
    else
      _ -> []
    end
  end

  defp file_size(path) do
    case File.stat(path) do
      {:ok, %{size: size}} -> size
      {:error, _} -> 0
    end
  end

  defp compute_hash(title, body) do
    content = "#{TextSimilarity.normalize_title(title)}:#{TextSimilarity.normalize_body(body)}"
    :crypto.hash(:sha256, content) |> Base.encode16(case: :lower) |> binary_part(0, 16)
  end

  defp find_similar_titles(title, records) do
    normalized = TextSimilarity.normalize_title(title)

    records
    |> Enum.map(&{TextSimilarity.normalize_title(&1.title), &1.hash})
    |> Enum.uniq_by(fn {indexed_title, _hash} -> indexed_title end)
    |> Enum.filter(fn {indexed_title, _hash} ->
      TextSimilarity.similarity(normalized, indexed_title) >= @similarity_threshold
    end)
    |> Enum.map(fn {indexed_title, hash} ->
      %{
        title: indexed_title,
        hash: hash,
        similarity: TextSimilarity.similarity(normalized, indexed_title)
      }
    end)
    |> Enum.sort_by(& &1.similarity, :desc)
    |> Enum.take(5)
  end

  defp truncate(string, max_length) do
    if String.length(string) > max_length do
      String.slice(string, 0, max_length - 3) <> "..."
    else
      string
    end
  end
end
