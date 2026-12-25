<!-- berrywiki
id: 01a2ac03-f062-83c1-8527-8ab4fb343f91
parent: null
position: 0
kind: page
tags:
  - index
  - overview
archived: false
-->
<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->

# feedback-o-tron — Wiki Home

Agent-drafted, human-consented feedback and bug filing. An AI agent (or a
person) drafts a report shaped to the receiving project's own templates;
nothing is sent until a human reads the whole payload at a terminal and
types yes. The MCP and HTTP doors never send.

This wiki explains feedback-o-tron for four audiences. Pick the section
that matches what you are doing.

| Section | Read it if you want to… |
|---|---|
| [[For-Users]] | file a report, or have an agent draft one for your consent |
| [[For-Platform-Maintainers]] | run, build, release and secure the tool and its CI |
| [[For-Developers]] | change the engine, add a channel, or add tests and gates |
| [[For-Theorists]] | read what is proven, tested, trusted, and still open |

Two pages serve every section: [[Glossary]] and
[[Status-And-Open-Items]].

## About this wiki

This is a BerryWiki notebook: plain Markdown pages in `wiki/`, each with a
hidden metadata block (id, parent, position, tags) that BerryWiki uses for
the tree and sidebar. The pages stay readable without BerryWiki, and this
folder is the source of truth; the GitHub wiki is a mirror to be synced
out, never hand-edited. Prose licence CC-BY-SA-4.0; code MPL-2.0.

Front doors stay canonical: `README.adoc` for humans, `EXPLAINME.adoc`
for the honest architecture account. This wiki teaches; it does not
replace them, and where it disagrees with them they win until fixed.
