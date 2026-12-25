<!-- berrywiki
id: 01a2ac03-f06d-877b-ae81-b29cecafce5b
parent: 01a2ac03-f062-83c1-8527-8ab4fb343f91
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

| Workflow | Last success | State |
|---|---|---|
| Mirror | 13/08/2026 | **Left off** until the owner says yes: once it starts, it pushes to other forges |

Governance (last success 01/10/2026), Hypatia (14/10/2026) and Scorecard
(15/10/2026) were on this list until they were repaired on 25/12/2026. All
three called `hyperpolymath/standards`, and GitHub's own answer to starting
them by hand was "workflow was not found". The address is now
`metadatastician/standards`. Two had a second cause, which showed only once
the address was right:

- Hypatia passed `GITHUB_TOKEN`, a secret the shared workflow does not declare.
- Scorecard did not grant `actions: read`, which the shared workflow asks for.

Mirror calls the old address too. The shared workflow declares every secret it
passes, so correcting the address alone is likely to start it.

Secret Scanner was a fifth, down from 24/12/2026 04:27 UTC until it was
repaired the same day. #134 passed it a secret the shared workflow does not
declare, and moved it back to a version whose jobs fail during setup.

On every push to `main` it scans the whole history. Until 25/12/2026 it reported
three findings there: an example in the documentation of `plug_crypto`, once in
each of two old commits, and a made-up token in an old version of
`audit_log_test.exs`. None is a real secret. The owner agreed to exempt those
three, and `.gitleaksignore` lists each by its exact fingerprint. Any other
finding still fails the `scan / gitleaks` check.

## What the repaired workflows report

From the first runs, on 25/12/2026. Governance also refused the ids of the
seven wiki pages and of the Julia package, which were not version 8. They have
new ones (`ESTATE-UUID-V8`, profile T). The lockfile job is still red, and the
repair did not cause it.

| Check | Finding | To settle it |
|---|---|---|
| Governance: Actions lockfile | `actions.lock` has no entry for Governance, Hypatia, Scorecard, Mirror and Deed/K9, and lacks actions used by SonarCloud and Wiki mirror | Run `gh actions-lock`; do not edit the file by hand |
| Hypatia (does not block) | `elixir-ci.yml` is said to hide formatting failures with `\|\| true` | False alarm: the step still ends with `exit 1` |
| Hypatia (does not block) | One critical "hardcoded secret" in `file_store.ex` | False alarm: example tokens in the documentation |
| Hypatia (does not block) | Its pons scan ended in an error, so it gave no result; it skips Elixir files | In the shared workflow, not here |
| Scorecard | Zero for branch protection, code review, fuzzing and the best-practices badge | Owner: settings and policy |

`HYPATIA_SCAN_PAT` is not set, so Governance does not check the live Actions
policy.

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
