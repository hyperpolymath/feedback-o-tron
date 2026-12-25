# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.EscriptSmokeTest do
  @moduledoc """
  End-to-end tests of the built binary. Tagged :escript and excluded by
  default; run with `mix escript.build && mix test --only escript`.
  """
  use ExUnit.Case, async: false

  @moduletag :escript
  @moduletag timeout: 60_000

  @bin Path.expand("../feedback-o-tron", __DIR__)

  @initialize ~s({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"smoke","version":"0"}}})

  setup_all do
    unless File.exists?(@bin) do
      flunk("#{@bin} is missing; run `mix escript.build` first")
    end

    # The binary under test must not write to the developer's own audit log.
    # Child processes inherit this.
    dir = Path.join(System.tmp_dir!(), "fot-smoke-state-#{System.unique_integer([:positive])}")
    System.put_env("FEEDBACK_O_TRON_STATE_DIR", dir)

    on_exit(fn ->
      System.delete_env("FEEDBACK_O_TRON_STATE_DIR")
      File.rm_rf!(dir)
    end)

    :ok
  end

  test "--version prints the canonical version" do
    assert {"feedback-o-tron v1.0.0\n", 0} = System.cmd(@bin, ["--version"])
  end

  test "--help names serve and never the old spelling" do
    {out, 0} = System.cmd(@bin, ["--help"])
    assert out =~ "feedback-o-tron serve"
    refute out =~ "a-tron"
  end

  test "submit --dry-run sends nothing and exits 0" do
    args = ["submit", "--repo", "o/r", "--title", "T", "--body", "B", "--dry-run"]
    {out, 0} = System.cmd(@bin, args, stderr_to_stdout: true)
    assert out =~ "[DRY RUN] github: Would submit"
  end

  # In the built binary modules load on first use, so this cannot be checked
  # from inside a test VM: every name except github used to be refused here.
  test "every platform that is built is accepted" do
    platforms =
      for platform <- Map.keys(FeedbackATron.Channel.registry()),
          FeedbackATron.Channel.built(platform) == :ok,
          do: to_string(platform)

    assert length(platforms) == 12
    args = ["submit", "--repo", "o/r", "--title", "T", "--body", "B", "--dry-run"]
    {out, 0} = System.cmd(@bin, args ++ Enum.flat_map(platforms, &["--platform", &1]))
    for name <- platforms, do: assert(out =~ "[DRY RUN] #{name}: Would submit")
  end

  test "a platform that is not built is refused, even for a dry run" do
    args = ["submit", "--repo", "o/r", "--title", "T", "--body", "B", "--dry-run", "--platform"]

    for name <- ["email", "reddit"] do
      {out, 1} = System.cmd(@bin, args ++ [name], stderr_to_stdout: true)
      assert out =~ "Error: #{name} is not built yet."
      refute out =~ "Would submit"
    end
  end

  test "an unknown platform is refused, and the known ones are named" do
    args = ["submit", "--repo", "o/r", "--title", "T", "--body", "B", "--platform", "gihub"]
    {out, 1} = System.cmd(@bin, args, stderr_to_stdout: true)
    assert out =~ "Unknown platform: gihub (known: bitbucket, bugzilla,"
  end

  test "a real submit without a terminal is refused with exit 3" do
    args = ["submit", "--repo", "o/r", "--title", "T", "--body", "B"]
    {out, 3} = System.cmd(@bin, args, stderr_to_stdout: true)
    assert out =~ "Title:        T"
    assert out =~ "not a terminal"
  end

  # `script` gives the program a terminal, so this is the whole route as a
  # person meets it: an assistant drafts over MCP, the server exits, and another
  # process shows the draft and opens the page. The browser is a shell script.
  test "a draft made over MCP is reviewed at a terminal and opened on a typed y" do
    script = System.find_executable("script") || flunk("`script` (util-linux) is needed")
    dir = Path.join(System.tmp_dir!(), "fot-review-bin-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    browser = Path.join(dir, "xdg-open")
    File.write!(browser, "#!/bin/sh\nprintf '%s\\n' \"$1\" >> '#{dir}/opened'\n")
    File.chmod!(browser, 0o755)
    env = [{"PATH", "#{dir}:#{System.get_env("PATH")}"}]

    call =
      Jason.encode!(%{
        jsonrpc: "2.0",
        id: 2,
        method: "tools/call",
        params: %{
          name: "submit_feedback",
          arguments: %{repo: "o/r", title: "Drafted over MCP", body: "one & two\nthree"}
        }
      })

    File.write!(Path.join(dir, "in"), @initialize <> "\n" <> call <> "\n")
    serve = "'#{@bin}' serve --no-http < '#{dir}/in' 2>/dev/null"
    {out, 0} = System.cmd("sh", ["-c", serve])
    [_, id] = Regex.run(~r/review ([0-9a-f]{16})/, out)

    assert {listed, 0} = System.cmd(@bin, ["review"])
    assert listed =~ "#{id}  o/r  Drafted over MCP"

    review = fn keys ->
      typed = "printf '#{keys}' | '#{script}' -qec \"'#{@bin}' review #{id}\" /dev/null"
      System.cmd("sh", ["-c", typed], env: env)
    end

    assert {_, 3} = System.cmd(@bin, ["review", id], env: env, stderr_to_stdout: true)
    assert {out, 3} = review.("n\\n")
    assert out =~ "one & two"
    refute File.exists?(Path.join(dir, "opened"))

    assert {_, 0} = review.("y\\n\\n")

    assert File.read!(Path.join(dir, "opened")) ==
             "https://github.com/o/r/issues/new?title=Drafted+over+MCP&body=one+%26+two%0Athree\n"
  end

  test "serve answers initialize on stdout, nothing else, and exits 0 at EOF" do
    err = Path.join(System.tmp_dir!(), "fot-smoke-#{System.unique_integer([:positive])}.err")

    script =
      "printf '%s\\n' '" <>
        @initialize <> "' | '" <> @bin <> "' serve --no-http 2>'" <> err <> "'"

    {out, 0} = System.cmd("sh", ["-c", script])
    File.rm(err)

    [line] = String.split(out, "\n", trim: true)

    assert %{"id" => 1, "result" => %{"serverInfo" => %{"name" => "feedback-o-tron"}}} =
             Jason.decode!(line)
  end

  test "serve opens the HTTP intake and closes it when stdin closes" do
    {:ok, probe} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(probe)
    :ok = :gen_tcp.close(probe)

    child =
      Port.open({:spawn_executable, @bin}, [
        :binary,
        :exit_status,
        args: ["serve", "--http-port", Integer.to_string(port)]
      ])

    health = "http://127.0.0.1:#{port}/health"

    assert wait_until(40, 250, fn ->
             match?(
               {:ok, %{status: 200, body: %{"status" => "ok", "service" => "feedback-o-tron"}}},
               Req.get(health, retry: false)
             )
           end),
           "HTTP intake never answered on #{health}"

    # Closing the port closes the child's stdin; the MCP loop sees EOF and
    # stops the VM, which is how an MCP host ends its server.
    Port.close(child)

    assert wait_until(40, 250, fn -> match?({:error, _}, Req.get(health, retry: false)) end),
           "HTTP intake still answering after stdin closed"
  end

  test "serve --no-stdio against an occupied port exits non-zero; it does not sleep" do
    {:ok, holder} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
    {:ok, port} = :inet.port(holder)

    child =
      Port.open({:spawn_executable, @bin}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: ["serve", "--no-stdio", "--http-port", Integer.to_string(port)]
      ])

    assert {:exited, code, output} = wait_for_port_exit(child, 30_000),
           "serve --no-stdio never exited against an occupied port. " <>
             "A door that cannot open must not leave the engine sleeping " <>
             "with nothing listening."

    :ok = :gen_tcp.close(holder)

    assert code != 0
    assert output =~ "did not start"
    assert output =~ "eaddrinuse"
    # Collision is fail-closed and legible: the exact address is named, no
    # substitute port is silently chosen, and the explicit override is given.
    assert output =~ "127.0.0.1:#{port}"
    assert output =~ "no substitute port was chosen"
    assert output =~ "serve --http-port N"
  end

  defp wait_for_port_exit(port, timeout, acc \\ "")

  defp wait_for_port_exit(_port, timeout, acc) when timeout <= 0, do: {:timeout, acc}

  defp wait_for_port_exit(port, timeout, acc) do
    receive do
      {^port, {:data, data}} -> wait_for_port_exit(port, timeout, acc <> data)
      {^port, {:exit_status, code}} -> {:exited, code, acc}
    after
      1_000 -> wait_for_port_exit(port, timeout - 1_000, acc)
    end
  end

  defp wait_until(0, _sleep_ms, _fun), do: false

  defp wait_until(tries, sleep_ms, fun) do
    if fun.() do
      true
    else
      Process.sleep(sleep_ms)
      wait_until(tries - 1, sleep_ms, fun)
    end
  end
end
