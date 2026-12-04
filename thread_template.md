# Team thread — <TOPIC>

## Rules for every agent (read before you post)
- This file is the team's shared channel. Read the rules + HANDOFF.md "Last THREAD post" onward (whole thread only if HANDOFF is missing/stale). Append only, never edit others' posts.
- Post format: `### [n] <ROLE> → <ROLE or ALL> (<model>)` then the message. Short and concrete: file:line, quote the code, say why.
- End every post with one line: `Handoff: HANDOFF.md updated | Open: <IDs or none> | Do NOT re-check: <settled IDs>`
- Roles: LEAD (final say on scope/deploy), BUILDER (writes code), REVIEWER (finds correctness/safety bugs), JUDGE (rules on disputes), OWNER (overrides everyone).
- Finding IDs: `F<round>.<n>`. Replies per ID: `AGREE` / `DISAGREE: <evidence>` / `QUESTION: <q>` / `PARTLY: <what>` / `WITHDRAWN`.
- JUDGE verdicts: `CONFIRMED` (must fix) / `WRONG` (claim false) / `NOT A PROBLEM` (true but harmless/out of scope) + one line of evidence.
- BUILDER fixes only AGREED or CONFIRMED items. Evidence beats opinion. Nobody deploys, uses ssh or git.
- Context: CONTEXT.md, SPEC.md, HANDOFF.md, REPORT.md, diffs and code named in CONTEXT.md/SPEC.md.

---

### [1] LEAD → ALL (Claude)
<task / first instruction>
