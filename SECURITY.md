# Security Policy

<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

## Supported versions

| Version | Supported |
| ------- | --------- |
| 1.x     | Yes       |
| < 1.0   | No        |

## Reporting a vulnerability

Please report vulnerabilities privately through GitHub's private
vulnerability reporting for this repository (Security tab → Report a
vulnerability), so a fix can be prepared before details are public.
Do not open a public issue for a suspected vulnerability, and never
include real credentials or tokens in a report.

feedback-o-tron handles other people's issue trackers and holds
channel credentials, so reports about the consent gate, credential
handling, or any path that could file without human consent are
especially welcome.

## Scope notes

- The MCP and HTTP doors are designed never to send; only terminal
  consent mints a filing capability. A way around that is a
  vulnerability.
- Credentials are resolved from the environment, forge CLI config,
  or the documented file store. A path that leaks them into drafts,
  audit logs, or filed reports is a vulnerability.
