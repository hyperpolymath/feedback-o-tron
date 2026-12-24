K9!
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
# adjust.k9.ncl - feedback-o-tron contractile:adjust, authored 2026-12-24.
# Declaration only: Yard leash, contract evaluation, no execution surface.
# The legacy .a2ml contractiles stay live until their family migrates;
# this component does not probe, spawn, write or reach the network.
{
  pedigree = {
    schema_version = "1.0.0",
    component_type = "contractile:adjust",
    semantics = "drift-tolerance-and-corrective-action",
    contractile_verb = "adjust",
    tier = 'Yard,
    authority = 'advisory,
    metadata = {
      name = "feedback-o-tron-adjust",
      version = "1.0.0",
      description = "Drift tolerances: experimental adapters are declared as such and drift is reported, not hidden.",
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
      { id = "experimental-adapters-declared", statement = "Version 1.0.0 core with experimental adapters; adapter maturity is declared, not implied by presence.", evidence = "README.adoc version badge" },
      { id = "evidence-honesty", statement = "TEST-EVIDENCE states what is actually proven; an unproven claim is labelled, not rounded up.", evidence = "TEST-EVIDENCE.adoc" },
      { id = "template-drift", statement = "Legacy .a2ml descriptiles and contractiles are template text in places; they retire family by family and are not extended.", evidence = ".machine_readable/contractiles/*.a2ml" },
  ],
}
