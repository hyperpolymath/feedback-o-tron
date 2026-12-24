K9!
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
# intend.k9.ncl - feedback-o-tron contractile:intend, authored 2026-12-24.
# Declaration only: Yard leash, contract evaluation, no execution surface.
# The legacy .a2ml contractiles stay live until their family migrates;
# this component does not probe, spawn, write or reach the network.
{
  pedigree = {
    schema_version = "1.0.0",
    component_type = "contractile:intend",
    semantics = "commitment-and-aspiration",
    contractile_verb = "intend",
    tier = 'Yard,
    authority = 'reporting,
    metadata = {
      name = "feedback-o-tron-intend",
      version = "1.0.0",
      description = "North star: agent-drafted, human-consented bug reporting, fluid for the sender and shaped for the receiver.",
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
      { id = "fluid-sender-shaped-receiver", statement = "Raw feedback arrives from any door; the filed report is shaped by the receiver repository's own issue-form template and taxonomy.", evidence = "README.adoc, What it is" },
      { id = "research-before-filing", statement = "Existing forge issues are searched and local submission history dedup-checked before anything is filed.", evidence = "README.adoc, Research before filing" },
      { id = "intent-preserving", statement = "The gate is usefulness, not tone: actionable core is salvaged, abuse stripped, and both facts reported.", evidence = "README.adoc, Intent-preserving" },
  ],
}
