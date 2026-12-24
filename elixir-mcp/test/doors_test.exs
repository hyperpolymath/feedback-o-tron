# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.DoorsTest do
  use ExUnit.Case, async: true

  alias FeedbackATron.Doors

  describe "config/2 defaults" do
    test "both doors closed, loopback 49722" do
      assert Doors.config([], %{}) == %{
               mcp_stdio: false,
               http: false,
               http_port: 49722,
               http_fallback_port: 17322,
               http_ip: {127, 0, 0, 1}
             }
    end
  end

  describe "config/2 precedence" do
    test "application env beats OS env" do
      sys = %{"FEEDBACK_O_TRON_MCP" => "1", "FEEDBACK_O_TRON_HTTP_PORT" => "9999"}

      assert %{mcp_stdio: false, http_port: 8123} =
               Doors.config([mcp_stdio: false, http_port: 8123], sys)
    end

    test "new env names open doors" do
      sys = %{"FEEDBACK_O_TRON_MCP" => "yes", "FEEDBACK_O_TRON_HTTP" => "on"}
      assert %{mcp_stdio: true, http: true} = Doors.config([], sys)
    end

    test "legacy env names still work" do
      sys = %{"FEEDBACK_A_TRON_MCP" => "true", "FEEDBACK_A_TRON_HTTP" => "1"}
      assert %{mcp_stdio: true, http: true} = Doors.config([], sys)
    end

    test "MCP_SERVER is the oldest spelling and still works" do
      assert %{mcp_stdio: true} = Doors.config([], %{"MCP_SERVER" => "1"})
    end

    test "the first present name decides: a new-name 0 beats a legacy 1" do
      sys = %{"FEEDBACK_O_TRON_MCP" => "0", "FEEDBACK_A_TRON_MCP" => "1"}
      assert %{mcp_stdio: false} = Doors.config([], sys)
    end

    test "values are trimmed and case-insensitive" do
      assert %{http: true} = Doors.config([], %{"FEEDBACK_O_TRON_HTTP" => " TRUE\n"})
      assert %{http: false} = Doors.config([], %{"FEEDBACK_O_TRON_HTTP" => "maybe"})
    end
  end

  describe "config/2 port and bind" do
    test "port and bind come from env" do
      sys = %{"FEEDBACK_O_TRON_HTTP_PORT" => "8123", "FEEDBACK_O_TRON_HTTP_BIND" => "0.0.0.0"}
      assert %{http_port: 8123, http_ip: {0, 0, 0, 0}} = Doors.config([], sys)
    end

    test "legacy port and bind names work" do
      sys = %{"FEEDBACK_A_TRON_HTTP_PORT" => "8124", "FEEDBACK_A_TRON_HTTP_BIND" => "::1"}
      assert %{http_port: 8124, http_ip: {0, 0, 0, 0, 0, 0, 0, 1}} = Doors.config([], sys)
    end

    test "a bad port or bind falls back to the default" do
      sys = %{"FEEDBACK_O_TRON_HTTP_PORT" => "seventy", "FEEDBACK_O_TRON_HTTP_BIND" => "nowhere"}
      assert %{http_port: 49722, http_ip: {127, 0, 0, 1}} = Doors.config([], sys)
      assert %{http_port: 49722} = Doors.config([], %{"FEEDBACK_O_TRON_HTTP_PORT" => "0"})
      assert %{http_port: 49722} = Doors.config([], %{"FEEDBACK_O_TRON_HTTP_PORT" => "70000"})
    end

    test "fallback belongs to the default primary only" do
      # Naming the default keeps the fallback (stapeln/Containerfile do).
      sys = %{"FEEDBACK_O_TRON_HTTP_PORT" => "49722"}
      assert %{http_fallback_port: 17322} = Doors.config([], sys)

      # Naming any other primary is exact: no invented fallback.
      sys = %{"FEEDBACK_O_TRON_HTTP_PORT" => "8123"}
      assert %{http_port: 8123, http_fallback_port: nil} = Doors.config([], sys)
      assert %{http_fallback_port: nil} = Doors.config([http_port: 8123], %{})

      # Explicit fallback wins; none/0 disables; bad value keeps 17322.
      sys = %{"FEEDBACK_O_TRON_HTTP_FALLBACK_PORT" => "19001"}
      assert %{http_fallback_port: 19001} = Doors.config([], sys)
      sys = %{"FEEDBACK_O_TRON_HTTP_FALLBACK_PORT" => "none"}
      assert %{http_fallback_port: nil} = Doors.config([], sys)
      sys = %{"FEEDBACK_O_TRON_HTTP_FALLBACK_PORT" => "banana"}
      assert %{http_fallback_port: 17322} = Doors.config([], sys)
      assert %{http_fallback_port: nil} = Doors.config([http_fallback_port: nil], %{})
    end

    test "application env accepts an ip tuple" do
      assert %{http_ip: {0, 0, 0, 0}} = Doors.config([http_ip: {0, 0, 0, 0}], %{})
    end
  end

  describe "children/1" do
    test "no children when both doors are closed" do
      assert Doors.children(Doors.config([], %{})) == []
    end

    test "the MCP child is the stdio server named feedback-o-tron" do
      [{FeedbackATron.MCP.Server, opts}] = Doors.children(Doors.config([mcp_stdio: true], %{}))
      assert opts[:name] == "feedback-o-tron"
      assert is_binary(opts[:version])

      assert opts[:tools] == [
               FeedbackATron.MCP.Tools.SubmitFeedback,
               FeedbackATron.MCP.Tools.ResearchFeedback,
               FeedbackATron.MCP.Tools.SynthesizeFeedback
             ]
    end

    test "the HTTP child is Bandit on the configured ip and port" do
      {:ok, probe} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(probe)
      :ok = :gen_tcp.close(probe)

      config = Doors.config([http: true, http_port: port, http_ip: {127, 0, 0, 1}], %{})
      [{Bandit, opts}] = Doors.children(config)
      assert opts[:plug] == FeedbackATron.HTTPIntake.Router
      assert opts[:scheme] == :http
      assert opts[:ip] == {127, 0, 0, 1}
      assert opts[:port] == port
    end

    test "a free port is still only a hint: the child is handed back either way" do
      {:ok, probe} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
      {:ok, port} = :inet.port(probe)
      :ok = :gen_tcp.close(probe)

      config = Doors.config([http: true, http_port: port, http_ip: {127, 0, 0, 1}], %{})

      assert [{Bandit, opts}] = Doors.children(config)
      assert opts[:port] == port
    end

    test "an occupied port is not silently dropped: the child is still handed back" do
      {:ok, holder} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
      {:ok, port} = :inet.port(holder)
      on_exit(fn -> :gen_tcp.close(holder) end)

      config = Doors.config([http: true, http_port: port, http_ip: {127, 0, 0, 1}], %{})

      # This is the whole point of the change. The engine used to probe the
      # port and quietly drop the child, so `serve --no-stdio` slept forever
      # with no door open and nothing said so. The door is now always asked
      # for, and the bind failure is left to surface at startup -- which the
      # next test measures.
      assert [{Bandit, opts}] = Doors.children(config)
      assert opts[:port] == port
    end

    test "starting a door that cannot bind fails instead of starting nothing" do
      Process.flag(:trap_exit, true)

      {:ok, holder} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
      {:ok, port} = :inet.port(holder)
      on_exit(fn -> :gen_tcp.close(holder) end)

      config = Doors.config([http: true, http_port: port, http_ip: {127, 0, 0, 1}], %{})
      children = Doors.children(config)

      assert {:error, reason} = Supervisor.start_link(children, strategy: :one_for_one)

      text = inspect(reason)
      assert text =~ "Bandit"
      assert text =~ "eaddrinuse"
    end
  end

  defp free_port do
    {:ok, probe} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(probe)
    :ok = :gen_tcp.close(probe)
    port
  end

  defp held_port do
    {:ok, holder} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, reuseaddr: true)
    {:ok, port} = :inet.port(holder)
    on_exit(fn -> :gen_tcp.close(holder) end)
    port
  end

  defp http_config(primary, fallback) do
    Doors.config(
      [http: true, http_port: primary, http_fallback_port: fallback, http_ip: {127, 0, 0, 1}],
      %{}
    )
  end

  describe "start_supervisor/3 port fallback" do
    import ExUnit.CaptureLog

    test "primary free: starts on the primary, no fallback announcement" do
      primary = free_port()
      fallback = free_port()

      log =
        capture_log(fn ->
          assert {:ok, pid, ^primary} =
                   Doors.start_supervisor(http_config(primary, fallback), [])

          Process.unlink(pid)
          on_exit(fn -> if Process.alive?(pid), do: Supervisor.stop(pid) end)
        end)

      refute log =~ "FALLING BACK"
    end

    test "primary occupied: falls back once to the fallback, loudly" do
      primary = held_port()
      fallback = free_port()

      log =
        capture_log(fn ->
          assert {:ok, pid, ^fallback} =
                   Doors.start_supervisor(http_config(primary, fallback), [])

          Process.unlink(pid)
          on_exit(fn -> if Process.alive?(pid), do: Supervisor.stop(pid) end)
        end)

      assert log =~ "FALLING BACK ONCE"
      assert log =~ "127.0.0.1:#{primary}"
      assert log =~ "127.0.0.1:#{fallback}"
      assert Application.get_env(:feedback_a_tron, :http_intake_port) == fallback
    end

    test "both occupied: fails closed naming both, tries nothing else" do
      Process.flag(:trap_exit, true)
      primary = held_port()
      fallback = held_port()

      log =
        capture_log(fn ->
          assert {:error,
                  {:http_intake_ports_occupied,
                   %{http_ip: {127, 0, 0, 1}, primary_port: ^primary, fallback_port: ^fallback},
                   _inner}} = Doors.start_supervisor(http_config(primary, fallback), [])
        end)

      # The one fallback was announced before it was attempted.
      assert log =~ "FALLING BACK ONCE"
    end

    test "no fallback configured: occupied primary fails, no hop" do
      Process.flag(:trap_exit, true)
      primary = held_port()

      assert {:error, reason} = Doors.start_supervisor(http_config(primary, nil), [])
      assert inspect(reason) =~ "eaddrinuse"
    end
  end
end
