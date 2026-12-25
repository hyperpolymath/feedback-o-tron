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

## Workflows that never start

Found on 24/12/2026. These fail before any job begins, so they do **not**
appear in the list of checks on a commit or pull request, which can look all
green. Look at the Actions tab as well, or list the runs that ended in
`failure` or `startup_failure`.

| Workflow | Failing since | Likely cause | To repair |
|---|---|---|---|
| Governance | October 2026 | Calls `hyperpolymath/standards`; the callers that work use `metadatastician/standards` | Change the owner |
| Scorecard | October 2026 | The same | Change the owner |
| Hypatia | about November 2026 | The same, and passes secrets the shared workflow does not declare | Change the owner; pass only declared secrets |
| Mirror | last success 13/08/2026 | The same as Hypatia | **Leave off** until the owner says yes: once it starts, it pushes to other forges |

The causes are read from the files and the dates; GitHub's own error messages
have not been seen.

Secret Scanner was a fifth, down from 24/12/2026 04:27 UTC until it was
repaired the same day. #134 passed it a secret the shared workflow does not
declare, and moved it back to a version whose jobs fail during setup.

On every push to `main` it scans the whole history and reports three findings:
an example in the documentation of `plug_crypto`, once in each of two old
commits, and a made-up token in an old version of `audit_log_test.exs`. None is
a real secret. The owner decides whether to exempt those three; until then the
`scan / gitleaks` check is red on `main`, and green on pull requests.

## Other items

First tag: what it means is for the owner to decide, and no tag exists yet.
At the least, `just test` and `just quality` pass, and the tool has been in
real use for a week.

Being tried: an assistant drafts, the tool keeps that exact draft, and
`feedback-o-tron review` shows it and opens GitHub's page filled in, for the
person to submit. Tested with a stand-in browser only. Before it could be a
release: open real filled-in pages while signed in, for a repository with
issue forms, one without, and one that is not yours.

Open items: a draft for a platform other than GitHub is not kept, so a person
has to retype it to send it; a container keeps its drafts inside itself, where
`review` on the host does not see them; the forge is not searched for duplicates before
a CLI send; the consent preview names the platform but not the configured
server; an MCP or HTTP caller that misspells a platform gets a GitHub draft;
nothing uses the C library in `ffi/zig`; SonarCloud project/token/Automatic Analysis (owner);
FileStore keep-or-remove; credential round-robin keep-or-remove;
required status checks (settings); cicd-squabbler + `CI / gate` attach
(actions.lock route + gate profile);
container build receipt.
