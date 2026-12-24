# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# The Mailman (SMTPS) and NNTP (NNTPS) channels against a TLS server on
# loopback, with certificate checking on. The server follows the protocol: in
# message data it reads until a line holding a single dot, and whatever comes
# after that is a command. That is what makes an unescaped body dangerous.
defmodule FeedbackATron.MailWireTest do
  use ExUnit.Case, async: false

  alias FeedbackATron.Channels.{Mailman, MailText, NNTP}

  @host "mail.example.org"

  setup_all do
    # A throwaway CA, trusted by this VM for the length of this module.
    names = [dNSName: String.to_charlist(@host), iPAddress: <<127, 0, 0, 1>>]
    san = {:Extension, {2, 5, 29, 17}, false, names}
    key = [key: {:namedCurve, :secp256r1}, digest: :sha256]

    %{server_config: server, client_config: client} =
      :public_key.pkix_test_data(%{
        server_chain: %{root: key, intermediates: [], peer: [{:extensions, [san]} | key]},
        client_chain: %{root: key, intermediates: [], peer: key}
      })

    pem =
      :public_key.pem_encode(for der <- client[:cacerts], do: {:Certificate, der, :not_encrypted})

    path = Path.join(System.tmp_dir!(), "fot-ca-#{System.unique_integer([:positive])}.pem")
    File.write!(path, pem)
    :ok = :public_key.cacerts_load(path)

    on_exit(fn ->
      File.rm!(path)
      :public_key.cacerts_clear()
    end)

    {:ok, tls: Keyword.take(server, [:cert, :key])}
  end

  setup do
    req = Req.default_options()
    answer = %{"Answer" => [%{"type" => 1, "data" => "127.0.0.1"}]}

    Req.default_options(
      plug: fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, Jason.encode!(answer))
      end
    )

    on_exit(fn -> Req.default_options(req) end)
  end

  # Serves one connection; the Task returns every command line it was given and
  # every message it accepted.
  defp serve(tls, greeting, reply) do
    {:ok, listener} =
      :ssl.listen(0, [:binary, packet: :line, active: false, ip: {127, 0, 0, 1}] ++ tls)

    {:ok, {_, port}} = :ssl.sockname(listener)

    task =
      Task.async(fn ->
        {:ok, socket} = :ssl.transport_accept(listener, 5_000)
        {:ok, socket} = :ssl.handshake(socket, 5_000)
        :ssl.send(socket, greeting <> "\r\n")
        converse(socket, reply, [], [])
      end)

    {port, task}
  end

  defp converse(socket, reply, commands, messages) do
    case :ssl.recv(socket, 0, 5_000) do
      {:ok, line} ->
        command = String.trim_trailing(line, "\r\n")
        answer = reply.(command)
        :ssl.send(socket, answer <> "\r\n")

        if String.starts_with?(answer, ["354", "340"]) do
          message = read_message(socket, [])
          :ssl.send(socket, "2#{if answer =~ "354", do: "50", else: "40"} accepted\r\n")
          converse(socket, reply, [command | commands], [message | messages])
        else
          converse(socket, reply, [command | commands], messages)
        end

      {:error, _} ->
        {Enum.reverse(commands), Enum.reverse(messages)}
    end
  end

  defp read_message(socket, lines) do
    case :ssl.recv(socket, 0, 5_000) do
      {:ok, ".\r\n"} -> lines |> Enum.reverse() |> Enum.join()
      {:ok, "." <> rest} -> read_message(socket, [rest | lines])
      {:ok, line} -> read_message(socket, [line | lines])
    end
  end

  # A title that tries to add a header, a body that tries to end the message
  # and open a second one.
  @hostile %{
    title: "Crash\r\nBcc: everyone@example.org",
    body: ".first line\n.\nMAIL FROM:<forged@example.org>\r\n.\r\nQUIT\rlast",
    repo: "o/r"
  }
  @hostile_received ".first line\r\n.\r\nMAIL FROM:<forged@example.org>\r\n.\r\nQUIT\r\nlast\r\n"

  test "SMTPS: one message arrives whole, and the text cannot leave it", %{tls: tls} do
    {port, server} =
      serve(tls, "220 ready", fn
        "EHLO" <> _ -> "250-hello\r\n250-AUTH PLAIN\r\n250 SIZE"
        "AUTH PLAIN " <> _ -> "235 ok"
        "DATA" -> "354 go on"
        "QUIT" -> "221 bye"
        _ -> "250 ok"
      end)

    cred = %{
      list_address: "list@example.org",
      smtp_server: @host,
      smtp_port: port,
      smtp_username: "u",
      smtp_password: "p"
    }

    assert {:ok, %{url: "mailto:list@example.org"}} = Mailman.submit(@hostile, cred, [])

    {commands, [message]} = Task.await(server)

    assert Enum.map(commands, &(&1 |> String.split() |> hd())) ==
             ~w(EHLO AUTH MAIL RCPT DATA QUIT)

    [headers, body] = String.split(message, "\r\n\r\n", parts: 2)
    assert headers =~ "Subject: Crash Bcc: everyone@example.org\r\n"
    refute headers =~ "\r\nBcc:"
    assert body == @hostile_received
  end

  test "NNTPS: one article arrives whole, and the text cannot leave it", %{tls: tls} do
    {port, server} =
      serve(tls, "200 ready", fn
        "AUTHINFO USER" <> _ -> "381 more"
        "AUTHINFO PASS" <> _ -> "281 ok"
        "POST" -> "340 go on"
        "QUIT" -> "205 bye"
        _ -> "500 what"
      end)

    cred = %{server: @host, port: port, newsgroup: "comp.test", username: "u", password: "p"}
    assert {:ok, %{platform: :nntp}} = NNTP.submit(@hostile, cred, [])

    {commands, [article]} = Task.await(server)
    assert commands == ["AUTHINFO USER u", "AUTHINFO PASS p", "POST", "QUIT"]

    [headers, body] = String.split(article, "\r\n\r\n", parts: 2)
    refute headers =~ "\r\nBcc:"
    assert body == @hostile_received
  end

  test "a server whose certificate is for another name gets nothing", %{tls: tls} do
    Process.flag(:trap_exit, true)
    {port, server} = serve(tls, "220 ready", fn _ -> "250 ok" end)
    cred = %{list_address: "l@example.org", smtp_server: "other.example.org", smtp_port: port}

    ExUnit.CaptureLog.capture_log(fn ->
      assert {:error, %{platform: :mailman, error: {:tls_alert, {_, detail}}}} =
               Mailman.submit(@hostile, cred, [])

      assert to_string(detail) =~ "hostname_check_failed"
    end)

    # The handshake never completes, so the server task dies on it.
    assert_receive {:EXIT, pid, _} when pid == server.pid, 6_000
  end

  # Same certificate setup, same mistake in the socket options.
  test "DNS over TLS gets an answer from a resolver", %{tls: tls} do
    {:ok, listener} =
      :ssl.listen(0, [:binary, packet: 2, active: false, ip: {127, 0, 0, 1}] ++ tls)

    {:ok, {_, port}} = :ssl.sockname(listener)

    Task.async(fn ->
      {:ok, socket} = :ssl.transport_accept(listener, 5_000)
      {:ok, socket} = :ssl.handshake(socket, 5_000)
      {:ok, <<txn::16, _flags::16, 1::16, 0::48, question::binary>>} = :ssl.recv(socket, 0, 5_000)
      record = <<0xC00C::16, 1::16, 1::16, 60::32, 4::16, 192, 0, 2, 7>>
      :ssl.send(socket, <<txn::16, 0x8180::16, 1::16, 1::16, 0::32, question::binary>> <> record)
      :ssl.recv(socket, 0, 5_000)
    end)

    assert {:ok, [{192, 0, 2, 7}]} =
             FeedbackATron.SecureDNS.do_dot_query({127, 0, 0, 1}, port, "example.org")
  end

  test "MailText leaves ordinary text alone" do
    assert MailText.header("Crash: naïve £") == "Crash: naïve £"
    assert MailText.body("one\r\ntwo") == "one\r\ntwo\r\n.\r\n"
    assert MailText.body("") == "\r\n.\r\n"
  end
end
