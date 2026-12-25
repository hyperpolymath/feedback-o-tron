<!-- berrywiki
id: 01a2ac03-f02b-834c-b63b-41d58430eebd
parent: 01a2ac03-f062-83c1-8527-8ab4fb343f91
position: 2
kind: page
tags:
  - audience
archived: false
-->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# For platform maintainers

## Runtime

Elixir escript on OTP 27+ (Elixir 1.17–1.19 matrix in CI), or the Wolfi
Containerfile in `packaging/` (digest-pinned, non-root, publish loopback
only: `-p 127.0.0.1:49722:49722`). Consent stays host-side and terminal.

## CI truth table

Elixir matrix, Dialyzer, CodeQL, Scorecard, Hypatia, secret-scanner and
SonarCloud workflows exist. Dialyzer runs without
`continue-on-error` (dialyxir is a real dependency); before that fix
its step failed on every run while the job stayed green. There is no
cicd-squabbler caller and no `CI / gate` yet: attaching either hits the
estate `actions.lock` decision, and the gate also needs a required-check
profile in proven-cicd-and-workflows. Required status checks are a
settings act for the owner. See [[Status-And-Open-Items]].
