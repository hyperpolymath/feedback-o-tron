K9!
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
# trust.k9.ncl - feedback-o-tron contractile:trust, authored 2026-12-24.
# Declaration only: Yard leash, contract evaluation, no execution surface.
# The legacy .a2ml contractiles stay live until their family migrates;
# this component does not probe, spawn, write or reach the network.
{
  pedigree = {
    schema_version = "1.0.0",
    component_type = "contractile:trust",
    semantics = "security-verification-and-authorised-probe",
    contractile_verb = "trust",
    tier = 'Yard,
    authority = 'blocking,
    metadata = {
      name = "feedback-o-tron-trust",
      version = "1.0.0",
      description = "Trust boundaries between agent doors, the human sender, credentials and the receiving forge.",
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
      { id = "agent-doors-draft-only", statement = "MCP and HTTP intake are trusted to draft and research, not to send; the send capability sits with the human at a terminal.", evidence = "README.adoc, Consent boundary" },
      { id = "receiver-template-authority", statement = "The target repository's own issue template is the authority for report fields; only what the receiver asked for is filed.", evidence = "README.adoc, What it is" },
      { id = "credential-custody", statement = "For a real send the GitHub CLI holds the token, or GITHUB_TOKEN is read from the environment; dry runs need no authentication.", evidence = "README.adoc, Install" },
  ],
}
