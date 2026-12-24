# Security Policy

`hyperpolymath/feedback-o-tron` is an agent-drafted, human-consented
bug/feedback filing tool: it holds channel credentials and files into
other people's issue trackers, so the consent gate and credential
handling are its sensitive surfaces. The MCP and HTTP doors never
send; only terminal consent mints a filing capability.

## Supported versions

Only the tip of `main` and the latest 1.x release are supported.
Older commits and releases are superseded, not maintained.

## Reporting a vulnerability

**Do not open a public issue.** Use one of these private channels:

1. [Private vulnerability reporting](https://github.com/hyperpolymath/feedback-o-tron/security/advisories/new)
   on this repository (preferred — keeps the report linked to the fix), or
2. Email the maintainer: `j.d.a.jewell@open.ac.uk`.

Include the affected file(s) and commit SHA, steps to reproduce, and the
impact you see. Never include real credentials or tokens in a report.
Reports are acknowledged within 7 days; fixes land as ordinary pull
requests and are credited in the release notes unless you ask otherwise.

## Scope notes

- A way to file without human terminal consent, or to leak channel
  credentials into drafts, audit logs, or filed reports, is a
  vulnerability.
- Findings from the estate's own scanners (Hypatia, CodeQL, secret
  scanning) are already tracked as code-scanning alerts.
- Supply-chain pins live in `.github/workflows/actions.lock`, verified
  in CI on every change — a stale lock fails the build rather than
  shipping.
