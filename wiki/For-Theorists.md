<!-- berrywiki
id: f4c194cf-6a84-53e7-86cb-ba0b81424750
parent: 5b36ed14-2644-52bd-b594-6eb5b3cd1c09
position: 4
kind: page
tags:
  - audience
archived: false
-->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# For theorists

## Claim kinds, kept apart

- **Proven**: machine-checked, receipt kept. Currently: nothing in this
  repository. The Idris2 contract is a specification; the proven library
  it references is partly proven with owed theorems.
- **Tested**: shown by tests running in CI, including the consent
  bypass check with a defeated-gate mutant that must fail.
- **Trusted**: assumed. Examples: forge APIs honour their schemas;
  Levenshtein dedup at the chosen threshold suppresses duplicates more
  often than genuine reports (empirical, admitted in EXPLAINME).

Consent is a capability bound to the exact report and destinations,
minted only at a terminal. The open theoretical hole is draft drift:
the agent-drafted payload and the human-confirmed payload can differ if
retyped, with no signed handoff artefact yet.
