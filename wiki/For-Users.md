<!-- berrywiki
id: 01a2ac03-f044-8567-97b8-2c7a90932f70
parent: 01a2ac03-f062-83c1-8527-8ab4fb343f91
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
