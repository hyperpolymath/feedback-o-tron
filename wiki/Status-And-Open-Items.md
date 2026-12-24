<!-- berrywiki
id: b7688221-a65d-5295-b4b4-d4a9efc8c272
parent: 5b36ed14-2644-52bd-b594-6eb5b3cd1c09
position: 6
kind: page
tags:
  - audience
archived: false
-->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# Status and open items

Dated 24/12/2026. Open PRs 0, open issues 0 at audit. Main checks were
16/17 with push `scan / gitleaks` failing while PR scans were green;
diagnosis packeted, not claimed clean.

GitHub wiki is a mirror of `wiki/` in this repository, synced by
the Wiki mirror workflow on pushes to main that touch `wiki/`;
edit `wiki/`, never the mirror.

First tag: what it means is for the owner to decide, and no tag exists yet.
At the least, `just test` and `just quality` pass, and the tool has been in
real use for a week.

Open items: a draft made at the MCP or HTTP door is not kept, so a person
has to retype it to send it; the forge is not searched for duplicates before
a CLI send; the consent preview names the platform but not the configured
server; an MCP or HTTP caller that misspells a platform gets a GitHub draft;
nothing uses the C library in `ffi/zig`; SonarCloud project/token/Automatic Analysis (owner);
FileStore keep-or-remove; credential round-robin keep-or-remove;
required status checks (settings); cicd-squabbler + `CI / gate` attach
(actions.lock route + gate profile);
container build receipt.
