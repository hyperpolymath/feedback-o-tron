K9!
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
# dust.k9.ncl - feedback-o-tron contractile:dust, authored 2026-12-24.
# Declaration only: Yard leash, contract evaluation, no execution surface.
# The legacy .a2ml contractiles stay live until their family migrates;
# this component does not probe, spawn, write or reach the network.
{
  pedigree = {
    schema_version = "1.0.0",
    component_type = "contractile:dust",
    semantics = "recovery-and-retirement",
    contractile_verb = "dust",
    tier = 'Yard,
    authority = 'advisory,
    metadata = {
      name = "feedback-o-tron-dust",
      version = "1.0.0",
      description = "Retirement: placeholders and superseded forms are removed, not carried as decoration.",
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
      { id = "placeholder-k9-removed", statement = "Template and example K9 files under .machine_readable/self-validating are deleted; they were never real contracts.", evidence = "Install checklist, standards docs/CONTRACTILE-DESCRIPTILE-VALIDATION.adoc" },
      { id = "a2ml-retirement", statement = "A2ML records retire to .deed and .k9.ncl family by family; no new A2ML is authored.", evidence = "Estate A2ML deprecation" },
  ],
}
