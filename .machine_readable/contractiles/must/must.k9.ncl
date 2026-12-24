K9!
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
# must.k9.ncl - feedback-o-tron contractile:must, authored 2026-12-24.
# Declaration only: Yard leash, contract evaluation, no execution surface.
# The legacy .a2ml contractiles stay live until their family migrates;
# this component does not probe, spawn, write or reach the network.
{
  pedigree = {
    schema_version = "1.0.0",
    component_type = "contractile:must",
    semantics = "invariant-assertion",
    contractile_verb = "must",
    tier = 'Yard,
    authority = 'blocking,
    metadata = {
      name = "feedback-o-tron-must",
      version = "1.0.0",
      description = "Release-blocking invariants, first of them the consent boundary: agent doors never send.",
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
      { id = "consent-boundary", statement = "Agent-facing doors (MCP and HTTP intake) never send; only a human at a terminal, after reading the whole payload and typing y, can file. There is no --yes.", evidence = "README.adoc, Consent boundary" },
      { id = "no-credential-handling-by-ai", statement = "Credentials are never created, read out or stored by an AI without explicit approval; installing the tool never authorises filing.", evidence = "README.adoc, Consent boundary" },
      { id = "no-silent-discard", statement = "Zero-signal hostility is rejected with a stated reason and audit-logged, never filed; genuine-but-thin feedback returns as open questions, never silently discarded.", evidence = "README.adoc, Intent-preserving" },
      { id = "no-secret-printing", statement = "Secrets are never printed to logs, errors or reports.", evidence = "SECURITY.md and the secret-printing fixes merged 2026-12-24" },
      { id = "announced-port-fallback", statement = "The primary port is 49722 with one announced fallback, 17322; binding fails closed, never a silent hop.", evidence = "Port move merged 2026-12-24" },
  ],
}
