K9!
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
# bust.k9.ncl - feedback-o-tron contractile:bust, authored 2026-12-24.
# Declaration only: Yard leash, contract evaluation, no execution surface.
# The legacy .a2ml contractiles stay live until their family migrates;
# this component does not probe, spawn, write or reach the network.
{
  pedigree = {
    schema_version = "1.0.0",
    component_type = "contractile:bust",
    semantics = "hard-stop-and-expiry-declaration",
    contractile_verb = "bust",
    tier = 'Yard,
    authority = 'blocking,
    metadata = {
      name = "feedback-o-tron-bust",
      version = "1.0.0",
      description = "Hard stops: conditions that bust a filing or a release rather than degrade quietly.",
      author = "Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>",
    },
    security = {
      leash = 'Yard,
      trust_level = "contract-eval-only",
      allow_network = false,
      allow_filesystem_write = false,
      allow_subprocess = false,
      signature_required = false,
      capabilities = [],
    },
    warnings = [
      "Advisory lane first: conformance findings are warnings until the owner flips this repository to enforce.",
      "A conforming declaration is not evidence the promise holds; that evidence is the named gate, test or audit.",
    ],
    side_effects = [],
  },
  promises = [
      { id = "consent-bypass-busts", statement = "Any path that files without the human reading the whole payload and consenting busts the design, however convenient.", evidence = "README.adoc, Consent boundary" },
      { id = "secret-disclosure-busts", statement = "A secret reaching a log, error or filed report busts the release until rotated and the printing path fixed.", evidence = "SECURITY.md" },
      { id = "duplicate-filing-busts", statement = "Filing without the dedup search and history check busts the filing; research comes first.", evidence = "README.adoc, Research before filing" },
  ],
}
