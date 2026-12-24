<!-- berrywiki
id: 233165a3-f6db-5107-a9d6-d4998cf4ead2
parent: 5b36ed14-2644-52bd-b594-6eb5b3cd1c09
position: 3
kind: page
tags:
  - audience
archived: false
-->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# For developers

## Shape

`elixir-mcp/` is the engine: Submitter, Consent capability, Deduplicator,
synthesis (template fetch/hydrate/validate/render), 14 channel adapters,
MCP server, HTTP intake, CLI. `src/abi/` is an Idris2 contract mirrored
by Elixir validation, not a boundary payloads cross; `ffi/zig/` builds a small C library that nothing calls.

## Tests and benches

28 test files under `elixir-mcp/test/`; `mix test` in CI on three Elixir
versions. `elixir-mcp/bench/throughput_bench.exs` benchmarks the
deduplicator with the standard library only. Evidence grading lives in
`TEST-EVIDENCE.adoc`: Elixir tests are Unproven tier in proven-tests
terms, property tests are property evidence, and nothing here is
Actually-Proven. Do not upgrade a claim without its receipt.
