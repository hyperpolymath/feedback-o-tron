# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
defmodule FeedbackATron.Channels.MailText do
  @moduledoc """
  Makes report text safe to put into an SMTP or NNTP conversation.

  Both protocols are line-based. A title containing a line break used to
  become extra headers (`Bcc:`, say), and a body containing a line with a
  single dot used to end the message, after which the server read the rest of
  the body as commands. Report text is drafted by assistants from input nobody
  has vetted, so neither may be possible.
  """

  @doc "One header value or command argument: control characters become a space."
  @spec header(term()) :: String.t()
  def header(value) do
    value |> to_string() |> String.replace(~r/[\x00-\x1F\x7F]+/, " ") |> String.trim()
  end

  @doc """
  A complete message body: CRLF line endings, dot-stuffed (RFC 5321 section
  4.5.2, RFC 3977 section 3.1.1), with the terminating line.
  """
  @spec body(term()) :: String.t()
  def body(text) do
    text
    |> to_string()
    |> String.split(["\r\n", "\n", "\r"])
    |> Enum.map_join("\r\n", fn
      "." <> _ = line -> "." <> line
      line -> line
    end)
    |> Kernel.<>("\r\n.\r\n")
  end
end
