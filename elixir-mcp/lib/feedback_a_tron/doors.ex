# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Doors do
  @moduledoc """
  Decides which doors the engine opens, and builds their child specs.

  The engine, the contract and the policy are one thing; the MCP stdio
  server and the HTTP intake are doors onto it. `config/2` is pure: it takes
  the `:doors` application env and the OS environment as a map, so it is
  unit-tested without touching either. Application env beats OS env; OS env
  beats the defaults; both doors are closed by default.

  OS env names are read new spelling first, legacy second; the first name
  that is *present* decides.

  The default HTTP port, 49722, is in the dynamic/private range
  (49152..65535): no IANA service owns it, unlike the old 7722, which sat
  unofficially inside Rockwell FactoryTalk's 7721..7723 block. The price of
  the dynamic range is that an operating system may hand 49722 to a
  temporary outgoing connection first. That collision falls back exactly
  once, to 17322 (an IANA-unassigned port), announced loudly in the log
  and on stderr; if 17322 is also occupied, startup fails closed with a
  diagnostic naming both ports (see `FeedbackATron.CLI`). There is never
  a random hop and the holder is never killed: this door is a
  consent/security surface and its address must stay predictable, so the
  only two addresses it can ever take by default are 49722 and 17322.
  `--http-port` / `FEEDBACK_O_TRON_HTTP_PORT` with any other value is an
  exact instruction and disables the fallback;
  `FEEDBACK_O_TRON_HTTP_FALLBACK_PORT` overrides or (`none`) disables the
  fallback port itself. The default bind is loopback only.

  A door that is asked for is a door that must open. `children/1` is pure and
  always answers with the child asked for; whether it can actually bind is the
  supervisor's problem, and a bind failure is a startup failure.
  """

  @default_port 49722
  @fallback_port 17322
  @default_ip {127, 0, 0, 1}

  @mcp_names ["FEEDBACK_O_TRON_MCP", "FEEDBACK_A_TRON_MCP", "MCP_SERVER"]
  @http_names ["FEEDBACK_O_TRON_HTTP", "FEEDBACK_A_TRON_HTTP"]
  @port_names ["FEEDBACK_O_TRON_HTTP_PORT", "FEEDBACK_A_TRON_HTTP_PORT"]
  @fallback_names ["FEEDBACK_O_TRON_HTTP_FALLBACK_PORT", "FEEDBACK_A_TRON_HTTP_FALLBACK_PORT"]
  @bind_names ["FEEDBACK_O_TRON_HTTP_BIND", "FEEDBACK_A_TRON_HTTP_BIND"]

  @tools [
    FeedbackATron.MCP.Tools.SubmitFeedback,
    FeedbackATron.MCP.Tools.ResearchFeedback,
    FeedbackATron.MCP.Tools.SynthesizeFeedback
  ]

  @type config :: %{
          mcp_stdio: boolean(),
          http: boolean(),
          http_port: 1..65535,
          http_fallback_port: 1..65535 | nil,
          http_ip: :inet.ip_address()
        }

  @spec config(keyword(), %{optional(String.t()) => String.t()}) :: config()
  def config(app_env, sys_env) when is_list(app_env) and is_map(sys_env) do
    port = pick(app_env, :http_port, parse_port(first_present(sys_env, @port_names)))

    %{
      mcp_stdio: pick(app_env, :mcp_stdio, on?(first_present(sys_env, @mcp_names))),
      http: pick(app_env, :http, on?(first_present(sys_env, @http_names))),
      http_port: port,
      http_fallback_port:
        pick(
          app_env,
          :http_fallback_port,
          parse_fallback(first_present(sys_env, @fallback_names), port)
        ),
      http_ip: pick(app_env, :http_ip, parse_ip(first_present(sys_env, @bind_names)))
    }
  end

  @spec children(config()) :: [{module(), keyword()}]
  def children(%{} = config) do
    mcp_children(config) ++ http_children(config)
  end

  @doc """
  Start the supervision tree, with the one announced port fallback.

  Primary first. Only an `eaddrinuse` on the primary, with a fallback
  configured, earns exactly one retry on the fallback port, announced at
  warning level and on stderr before the retry. Any other failure, a
  fallback failure, or no fallback configured returns the error untouched
  (both-occupied is wrapped so the caller can name both ports). No other
  port is ever tried and no holder is ever disturbed.
  """
  @spec start_supervisor(config(), [Supervisor.child_spec() | {module(), term()}], keyword()) ::
          {:ok, pid(), 1..65535 | nil} | {:error, term()}
  def start_supervisor(config, core_children, opts \\ []) do
    opts = Keyword.put_new(opts, :strategy, :one_for_one)

    case start_link_trapped(core_children ++ children(config), opts) do
      {:ok, pid} ->
        {:ok, pid, if(config.http, do: config.http_port)}

      {:error, reason} ->
        maybe_fallback(config, core_children, opts, reason)
    end
  end

  # A failed child start exits the linked supervisor; trap so the
  # failure arrives as {:error, reason} the caller can diagnose,
  # instead of killing the caller (the CLI, or a test) outright.
  defp start_link_trapped(children, opts) do
    was_trapping = Process.flag(:trap_exit, true)
    result = Supervisor.start_link(children, opts)

    receive do
      {:EXIT, _pid, _reason} -> :ok
    after
      0 -> :ok
    end

    Process.flag(:trap_exit, was_trapping)
    result
  end

  defp maybe_fallback(
         %{http: true, http_ip: ip, http_port: primary, http_fallback_port: fallback} = config,
         core_children,
         opts,
         reason
       )
       when is_integer(fallback) and fallback != primary do
    if String.contains?(inspect(reason), "eaddrinuse") do
      announce_fallback(ip, primary, fallback)
      fallback_config = %{config | http_port: fallback, http_fallback_port: nil}

      case start_link_trapped(core_children ++ children(fallback_config), opts) do
        {:ok, pid} ->
          Application.put_env(:feedback_a_tron, :http_intake_port, fallback)
          {:ok, pid, fallback}

        {:error, fallback_reason} ->
          if String.contains?(inspect(fallback_reason), "eaddrinuse") do
            {:error,
             {:http_intake_ports_occupied,
              %{http_ip: ip, primary_port: primary, fallback_port: fallback}, fallback_reason}}
          else
            {:error, fallback_reason}
          end
      end
    else
      {:error, reason}
    end
  end

  defp maybe_fallback(_config, _core_children, _opts, reason), do: {:error, reason}

  defp announce_fallback(ip, primary, fallback) do
    message =
      "feedback-o-tron: HTTP intake primary #{:inet.ntoa(ip)}:#{primary} is " <>
        "already in use (eaddrinuse); FALLING BACK ONCE to " <>
        "#{:inet.ntoa(ip)}:#{fallback}. No other port will be tried; if " <>
        "#{fallback} is also occupied, startup fails. Callers wired to " <>
        "#{primary} (for example the boj cartridge) must use #{fallback} " <>
        "for this run, or free #{primary} and restart."

    require Logger
    Logger.warning(message)
    IO.puts(:stderr, message)
  end

  defp mcp_children(%{mcp_stdio: true}) do
    [
      {FeedbackATron.MCP.Server,
       name: "feedback-o-tron",
       version: Application.spec(:feedback_a_tron, :vsn) |> to_string(),
       tools: @tools}
    ]
  end

  defp mcp_children(_), do: []

  # The HTTP door is either open or the engine is broken. It is never quietly
  # absent.
  #
  # There used to be a `port_free?/1` probe here: listen on the port, close the
  # socket, and drop the Bandit child if the probe failed. That was two defects
  # in one. It was a check-then-bind race — whatever owned the port at probe
  # time could take it again before Bandit bound, and whatever took it after
  # the probe made Bandit fail anyway. And it made the failure invisible:
  # `serve --no-stdio` dropped the only door it had and then slept forever,
  # looking healthy and serving nothing.
  #
  # Bandit binds for us now. A bind failure propagates out of the supervision
  # tree, and `FeedbackATron.CLI` reports it and exits non-zero.
  defp http_children(%{http: true, http_ip: ip, http_port: port}) do
    [{Bandit, plug: FeedbackATron.HTTPIntake.Router, scheme: :http, ip: ip, port: port}]
  end

  defp http_children(_), do: []

  defp pick(app_env, key, fallback) do
    case Keyword.fetch(app_env, key) do
      {:ok, value} -> value
      :error -> fallback
    end
  end

  defp first_present(sys_env, names) do
    Enum.find_value(names, fn name -> Map.get(sys_env, name) end)
  end

  defp on?(nil), do: false

  defp on?(value) when is_binary(value) do
    String.downcase(String.trim(value)) in ["1", "true", "yes", "on"]
  end

  defp parse_port(nil), do: @default_port

  defp parse_port(value) do
    case Integer.parse(String.trim(value)) do
      {port, ""} when port in 1..65535 -> port
      _ -> @default_port
    end
  end

  # The fallback belongs to the default primary. Naming any other primary
  # port is an exact instruction, so no fallback is invented for it; an
  # explicit fallback name always wins, and "none"/"0" disables it.
  defp parse_fallback(nil, @default_port), do: @fallback_port
  defp parse_fallback(nil, _other_port), do: nil

  defp parse_fallback(value, _port) do
    case String.downcase(String.trim(value)) do
      "none" ->
        nil

      "0" ->
        nil

      _ ->
        case Integer.parse(String.trim(value)) do
          {port, ""} when port in 1..65535 -> port
          _ -> @fallback_port
        end
    end
  end

  defp parse_ip(nil), do: @default_ip

  defp parse_ip(value) do
    case :inet.parse_address(String.to_charlist(String.trim(value))) do
      {:ok, ip} -> ip
      {:error, _} -> @default_ip
    end
  end
end
