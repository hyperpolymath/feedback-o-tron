#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# Would test/review_test.exs notice? Breaks `feedback-o-tron review` in one way
# at a time, in a copy, and requires the tests to fail each time. A test that
# has never been seen to fail is not evidence.
#
# Usage: scripts/review_mutants.sh   (run from elixir-mcp/, after mix deps.get)

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

deps="$(cd "${MIX_DEPS_PATH:-deps}" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/.github" "$work/elixir-mcp"
cp -r ../.github/ISSUE_TEMPLATE "$work/.github/"
cp -r lib test config mix.exs mix.lock "$work/elixir-mcp/"
export MIX_ENV=test MIX_DEPS_PATH="$deps" MIX_BUILD_PATH="$work/build"
cd "$work/elixir-mcp"

tests() { mix test test/review_test.exs >"$work/out" 2>&1; }

echo "==> the real code"
tests || { cat "$work/out"; echo "FAIL: the tests do not pass on the real code"; exit 1; }

survived=0
# mutant NAME FILE FROM TO: replace one line's text and expect failing tests.
mutant() {
  local name="$1" file="lib/feedback_a_tron/$2" from="$3" to="$4"
  cp "$file" "$work/original"
  FROM="$from" TO="$to" elixir -e '
    [file] = System.argv()
    [from, to] = Enum.map(~w(FROM TO), &System.fetch_env!/1)
    [before, rest] = file |> File.read!() |> String.split(from, parts: 2)
    File.write!(file, before <> to <> rest)
  ' "$file" || { echo "FAIL: '$name' no longer matches the code"; exit 1; }

  # A mutant that does not compile proves nothing about the tests.
  mix compile >"$work/out" 2>&1 || { cat "$work/out"; echo "FAIL: '$name' does not compile"; exit 1; }

  if tests; then
    echo "SURVIVED: $name"
    survived=1
  else
    echo "caught:   $name ($(grep -Eo '[0-9]+ failures?' "$work/out" | tail -1))"
  fi
  cp "$work/original" "$file"
}

mutant "opens the page before asking" review.ex \
  'IO.puts("Opening GitHub' \
  '{:ok, early} = Handoff.approve(draft); Handoff.open(draft, early, browser[:browser]); IO.puts("Opening GitHub'
mutant "takes Enter for a yes" review.ex 'yes when yes in ["y", "yes"]' 'yes when yes in ["y", "yes", ""]'
mutant "opens without checking the yes" handoff.ex \
  ':ok <- Consent.redeem(token, draft, consent_opts(link))' ':ok <- if(token == :never, do: :never, else: :ok)'
mutant "yes not tied to the text" handoff.ex 'handoff_link: link]' 'handoff_link: is_binary(link)]'
mutant "cuts a long report short" handoff.ex \
  'do: {:ok, link}, else: {:error, :too_long}' 'do: {:ok, link}, else: {:ok, binary_part(link, 0, @max_link)}'
mutant "reads the draft again after showing it" review.ex \
  'defp open(draft, page, ask, browser) do' \
  'defp open(shown, page, ask, browser) do
    draft = case Drafts.load(shown.id) do {:ok, d} -> d; _ -> %{shown | body: "something else"} end'
mutant "accepts a changed file" drafts.ex 'valid?(stored) and id(stored) == id do' 'valid?(stored) do'
mutant "lets a repository name change the address" handoff.ex 'if repo =~ ~r/\A' 'if true or repo =~ ~r/\A'
mutant "prints hidden characters as they are" review.ex '#{CLI.indent(draft.body)}' '#{draft.body}'
mutant "lets others read a draft" drafts.ex 'File.chmod(part, 0o600)' 'File.chmod(part, 0o644)'

[[ "$survived" = 0 ]] || { echo "FAIL: the tests miss at least one broken version"; exit 1; }
echo "PASS: every broken version was caught"
