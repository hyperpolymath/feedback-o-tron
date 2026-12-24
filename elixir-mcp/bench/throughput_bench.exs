# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
# Deduplicator throughput bench, standard library only.
#
# The previous version required Benchee, which is not a dependency in
# mix.exs, so it could not run at all. This version uses :timer.tc/1 and
# runs anywhere the app compiles:
#
#   mix run bench/throughput_bench.exs
#
# A number is evidence only with command, commit and machine recorded
# beside it (see TEST-EVIDENCE.adoc). Warmup runs are discarded.

alias FeedbackATron.Deduplicator

# Never bench against the developer's own submission history.
Application.stop(:feedback_a_tron)

Application.put_env(
  :feedback_a_tron,
  :state_dir,
  Path.join(System.tmp_dir!(), "feedback-a-tron-bench-#{System.pid()}")
)

{:ok, _} = Application.ensure_all_started(:feedback_a_tron)

case Process.whereis(Deduplicator) do
  nil -> {:ok, _pid} = Deduplicator.start_link([])
  _pid -> :ok
end

Deduplicator.clear()

for i <- 1..200 do
  Deduplicator.record(
    %{title: "Pre-seeded issue number #{i} for bench warm-up",
      body: "Pre-seeded body content #{i} with some variability to spread the index"},
    :github,
    %{status: :submitted}
  )
end

Process.sleep(300)

fresh = %{title: "Brand new issue nobody has ever seen", body: "Completely novel body content"}
recorded = %{title: "Pre-seeded issue number 42 for bench warm-up",
             body: "Pre-seeded body content 42 with some variability to spread the index"}

bench = fn name, fun ->
  for _ <- 1..100, do: fun.()
  n = 1_000
  {micros, _} = :timer.tc(fn -> for _ <- 1..n, do: fun.() end)
  IO.puts("#{name}: #{Float.round(micros / n, 2)} µs/op over #{n} ops")
end

bench.("check/1 unique (cache miss)", fn -> Deduplicator.check(fresh) end)
bench.("check/1 duplicate (cache hit)", fn -> Deduplicator.check(recorded) end)
bench.("stats/0", fn -> Deduplicator.stats() end)
bench.("get_history/1 miss", fn -> Deduplicator.get_history("deadbeef00000000") end)
bench.("sha256 derivation", fn ->
  :crypto.hash(:sha256, "some title:some body") |> Base.encode16(case: :lower) |> binary_part(0, 16)
end)
