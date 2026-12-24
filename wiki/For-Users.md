<!-- berrywiki
id: 9dfc0f03-608b-572c-b73a-c4675cf8b2dd
parent: 5b36ed14-2644-52bd-b594-6eb5b3cd1c09
position: 1
kind: page
tags:
  - audience
archived: false
-->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# For users

## What it does for you

You describe a problem; feedback-o-tron researches duplicates, shapes the
report to the receiving project's own issue form, and shows you the exact
payload. You consent at a terminal, or nothing is filed. 14 channel
adapters exist; Bugzilla is the validated one (two real Fedora filings,
07/02/2026), the rest are experimental and say so.

## Ports and consent

The localhost HTTP intake listens on 49722, falls back once, loudly, to
17322 if occupied, and fails closed if both are taken. It binds loopback
only and never sends: it returns a draft needing your consent.

## Credentials

Tokens come from the environment, forge CLI config, or a file store.
Never paste a token into a report, an issue, or a chat. To check one is
set without printing it: `test -n "$GITHUB_TOKEN" && echo set`.
