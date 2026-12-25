# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Drafts do
  @moduledoc """
  Reports an assistant drafted, kept until a person reviews them.

  The MCP and HTTP doors never send. They used to forget the text as well, so
  a person had to type it again, and what they approved could differ from what
  was drafted. `feedback-o-tron review ID` reads the draft from here instead.

  A draft's id is a digest of its content. The same report drafted twice is one
  draft, and a file whose text no longer matches its id is refused.

  Unlike the audit log and the submission history, a draft has to hold the body
  of the report. So the files are readable by their owner only, go away when the
  report is filed or discarded, and expire after 14 days. Nothing runs in the
  background: an expired draft is deleted the next time drafts are used.
  """

  alias FeedbackATron.StateDir
  alias FeedbackATron.Synthesis.FormRenderer

  @max_age_s 14 * 24 * 60 * 60
  # A client that drafts in a loop must not fill the disk.
  @max_drafts 100
  @max_bytes 1_000_000

  @typedoc """
  `body` is the whole text, as shown, copied or pasted. For a report that answers
  an issue form, `fields` holds its questions and answers and `body` is rendered
  from them as GitHub does, never
  stored beside them: two copies could differ, and then what a person read would
  not be what the link carries.

  `fillable` is false for an answer that a link cannot fill in (see
  `FeedbackATron.Handoff`). `render` is the language GitHub shows the answer in.
  """
  @type field :: %{
          id: String.t(),
          label: String.t(),
          fillable: boolean(),
          render: String.t() | nil,
          value: String.t() | [String.t()] | nil
        }
  @type t :: %{
          id: String.t(),
          repo: String.t(),
          title: String.t(),
          body: String.t(),
          labels: [String.t()],
          template: String.t() | nil,
          fields: [field()]
        }

  @doc """
  Keep a report. Returns the draft with its id, or why it was not kept.

  `report` may carry `:form`, a map of `:template` and `:fields`.
  """
  @spec save(map(), [String.t()]) :: {:ok, t()} | {:error, String.t()}
  def save(%{repo: repo, title: title, body: body} = report, labels) do
    form = Map.get(report, :form)

    stored = %{
      "repo" => repo,
      "title" => title,
      "labels" => labels,
      "body" => if(form, do: nil, else: body),
      "template" => form && form.template,
      "fields" => if(form, do: Enum.map(form.fields, &to_row/1), else: [])
    }

    with true <- valid?(stored) || {:error, "it is not plain text"},
         json = Jason.encode!(stored),
         true <- byte_size(json) <= @max_bytes || {:error, "it is too large"},
         {:ok, dir} <- dir(),
         id = id(stored),
         path = path(dir, id),
         true <- room?(dir, path) || {:error, "#{@max_drafts} drafts are already waiting"},
         :ok <- write(path, json) do
      {:ok, from_stored(stored, id)}
    else
      {:error, reason} when is_binary(reason) -> {:error, reason}
      {:error, reason} -> {:error, "#{:file.format_error(reason)}"}
    end
  end

  @doc "Read a draft once. What is returned is what the person is shown and what is handed over."
  @spec load(String.t()) :: {:ok, t()} | {:error, :not_found | :changed}
  def load(id) do
    # The id becomes a file name, so it is checked before it is used as one.
    with true <- id?(id),
         {:ok, dir} <- dir(),
         {:ok, json} <- File.read(path(dir, id)) do
      decode(json, id)
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "Every readable draft, newest first."
  @spec list() :: [t()]
  def list do
    case dir() do
      {:ok, dir} ->
        dir
        |> ids()
        |> Enum.sort_by(&modified(path(dir, &1)), :desc)
        |> Enum.flat_map(fn id ->
          case load(id) do
            {:ok, draft} -> [draft]
            {:error, _} -> []
          end
        end)

      {:error, _} ->
        []
    end
  end

  @doc "Forget a draft, and the copy `export_body/1` made."
  @spec delete(String.t()) :: :ok
  def delete(id) do
    with true <- id?(id), {:ok, dir} <- dir() do
      File.rm(path(dir, id))
      File.rm(body_path(dir, id))
    end

    :ok
  end

  @doc "Write the body alone to a private file, to copy from. Returns its path."
  @spec export_body(t()) :: {:ok, Path.t()} | {:error, File.posix()}
  def export_body(%{id: id, body: body}) do
    with {:ok, dir} <- dir(),
         path = body_path(dir, id),
         :ok <- write(path, body) do
      {:ok, path}
    end
  end

  defp decode(json, id) do
    with {:ok, stored} <- Jason.decode(json),
         true <- valid?(stored) and id(stored) == id do
      {:ok, from_stored(stored, id)}
    else
      _ -> {:error, :changed}
    end
  end

  defp from_stored(stored, id) do
    fields =
      for [id, label, fillable, render, value] <- stored["fields"],
          do: %{id: id, label: label, fillable: fillable, render: render, value: value}

    %{
      id: id,
      repo: stored["repo"],
      title: stored["title"],
      labels: stored["labels"],
      template: stored["template"],
      fields: fields,
      body: stored["body"] || rendered(fields)
    }
  end

  defp rendered(fields) do
    FormRenderer.render(
      %{fields: Enum.map(fields, &Map.put(&1, :type, :answer))},
      Map.new(fields, &{&1.id, &1.value})
    )
  end

  defp to_row(field), do: [field.id, field.label, field.fillable, field.render, field.value]

  # A list, not a map: its encoding has one order.
  defp id(stored) do
    content = Enum.map(~w(repo title labels body template fields), &stored[&1])

    :sha256
    |> :crypto.hash(Jason.encode!(content))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  # Exactly one of the two shapes: a body, or a template with its answers.
  defp valid?(%{
         "repo" => repo,
         "title" => title,
         "labels" => labels,
         "body" => body,
         "template" => template,
         "fields" => fields
       })
       when is_list(labels) and is_list(fields) do
    Enum.all?([repo, title | labels], &text?/1) and
      if is_nil(body),
        do: text?(template) and fields != [] and Enum.all?(fields, &row?/1),
        else: text?(body) and is_nil(template) and fields == []
  end

  defp valid?(_), do: false

  defp row?([id, label, fillable, render, value]) do
    text?(id) and text?(label) and is_boolean(fillable) and (is_nil(render) or text?(render)) and
      (is_nil(value) or text?(value) or (is_list(value) and Enum.all?(value, &text?/1)))
  end

  defp row?(_), do: false

  defp text?(value), do: is_binary(value) and String.valid?(value)

  defp id?(id), do: id =~ ~r/\A[0-9a-f]{16}\z/

  # Not StateDir.ensure!/1: its fallback is a directory only this run knows,
  # and a draft is there to be read by another one.
  defp dir do
    with {:ok, state} <- StateDir.private(StateDir.configured()),
         {:ok, dir} <- StateDir.private(Path.join(state, "drafts")) do
      expire(dir)
      {:ok, dir}
    end
  end

  defp expire(dir) do
    oldest = System.os_time(:second) - @max_age_s
    paths = for name <- File.ls!(dir), do: Path.join(dir, name)
    for path <- paths, modified(path) < oldest, do: File.rm(path)

    # A copy for pasting is newer than its draft, and must not outlive it.
    for path <- paths,
        Path.extname(path) == ".md",
        not File.exists?(Path.rootname(path) <> ".json"),
        do: File.rm(path)
  end

  defp modified(path) do
    case File.stat(path, time: :posix) do
      {:ok, %{mtime: mtime}} -> mtime
      {:error, _} -> 0
    end
  end

  defp ids(dir) do
    for name <- File.ls!(dir), Path.extname(name) == ".json", do: Path.rootname(name)
  end

  # A report that is drafted again takes the place it already has.
  defp room?(dir, path), do: File.exists?(path) or length(ids(dir)) < @max_drafts

  defp path(dir, id), do: Path.join(dir, id <> ".json")
  defp body_path(dir, id), do: Path.join(dir, id <> ".md")

  # Renamed into place, so that a reader never sees half a draft.
  defp write(path, content) do
    part = "#{path}.#{System.unique_integer([:positive])}.part"

    with :ok <- File.write(part, content),
         :ok <- File.chmod(part, 0o600) do
      File.rename(part, path)
    end
  end
end
