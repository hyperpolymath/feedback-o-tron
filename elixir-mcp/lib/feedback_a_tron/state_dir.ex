# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.StateDir do
  @moduledoc """
  The one directory this engine writes to, readable by its owner only.

  The audit log and the submission history describe what a person reported and
  where. They used to go to the shared temp directory with the default umask,
  so any local account could read them. They now live in, first match wins:

  1. the `:state_dir` application env (tests)
  2. `FEEDBACK_O_TRON_STATE_DIR`
  3. `$XDG_STATE_HOME/feedback-a-tron`
  4. `~/.local/state/feedback-a-tron`

  The directory is mode 0700 and the files 0600. An existing directory that
  other accounts can read is never re-permissioned (it may be `/tmp`); a
  private `feedback-a-tron` directory inside it is used instead. If no private
  directory can be made there, a
  fresh private directory under the temp directory is used and a warning says
  so: an unwritable home must not stop the engine, and must not make it write
  somewhere public either.
  """

  import Bitwise
  require Logger

  @dir_name "feedback-a-tron"

  @doc "The configured directory, without creating it."
  @spec configured() :: Path.t()
  def configured do
    Application.get_env(:feedback_a_tron, :state_dir) ||
      present(System.get_env("FEEDBACK_O_TRON_STATE_DIR")) ||
      Path.join(xdg_state_home(), @dir_name)
  end

  @doc "Create `dir` owner-only if needed and return a directory that is safe to write to."
  @spec ensure!(Path.t()) :: Path.t()
  def ensure!(dir \\ configured()) do
    case private(dir) do
      {:ok, private_dir} ->
        private_dir

      {:error, reason} ->
        fallback =
          Path.join(
            System.tmp_dir!(),
            @dir_name <> "-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
          )

        # mkdir, not mkdir_p: an existing path here would not be ours.
        :ok = File.mkdir(fallback)
        :ok = File.chmod(fallback, 0o700)

        Logger.warning(
          "cannot use state directory #{dir} (#{inspect(reason)}); " <>
            "using #{fallback} for this run only"
        )

        fallback
    end
  end

  @doc "Open `path` for appending, creating it owner-only."
  @spec open_append(Path.t()) :: {:ok, File.io_device()} | {:error, File.posix()}
  def open_append(path) do
    # The directory is already 0700, so nobody else can open the file in the
    # moment between creating it and narrowing its mode.
    with {:ok, handle} <- File.open(path, [:append, :utf8]),
         :ok <- File.chmod(path, 0o600) do
      {:ok, handle}
    end
  end

  @doc "True when `path` exists and accounts other than its owner have any access to it."
  @spec exposed?(Path.t()) :: boolean()
  def exposed?(path) do
    case File.stat(path) do
      {:ok, %{mode: mode}} -> band(mode, 0o077) != 0
      {:error, _} -> false
    end
  end

  @doc """
  As `ensure!/1`, but an error instead of a directory only this run knows about.
  """
  @spec private(Path.t()) :: {:ok, Path.t()} | {:error, File.posix()}
  def private(dir) do
    cond do
      not File.exists?(dir) -> own(dir)
      not exposed?(dir) -> own(dir)
      Path.basename(dir) == @dir_name -> own(dir)
      true -> private(Path.join(dir, @dir_name))
    end
  end

  # chmod succeeds only for the owner, so a directory somebody else planted at
  # this path is refused rather than written to.
  defp own(dir) do
    with :ok <- File.mkdir_p(dir),
         :ok <- File.chmod(dir, 0o700) do
      {:ok, dir}
    end
  end

  defp xdg_state_home do
    present(System.get_env("XDG_STATE_HOME")) || Path.expand("~/.local/state")
  end

  defp present(nil), do: nil
  defp present(""), do: nil
  defp present(value), do: value
end
