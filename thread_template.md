# Team thread — <TOPIC>

## Rules for every agent (read before you post)
- This file is the team's shared channel. Read the rules + HANDOFF.md "Last THREAD post" onward (whole thread only if HANDOFF is missing/stale). Append only, never edit others' posts.
- Post format: `### [n] <ROLE> → <ROLE or ALL> (<model>)` then the message. Short and concrete: file:line, quote the code, say why.
- End every post with one line: `Handoff: HANDOFF.md updated | Open: <IDs or none> | Do NOT re-check: <settled IDs>`
- Roles: LEAD (final say on disputed findings, scope and deploy), BUILDER (writes code, fixes; never argues findings), REVIEWER (finds correctness/safety bugs), JUDGE (replies to every finding), OWNER (overrides everyone).
- Finding IDs: `F<round>.<n>`. JUDGE replies per ID: `AGREE` (real, must fix) / `DISAGREE: <evidence>` / `QUESTION: <what LEAD must decide>`.
- LEAD decides every DISAGREE/QUESTION: `F<id>: CONFIRMED` (must fix) or `F<id>: REJECTED` (no fix), then runs `team.sh resume`.
- BUILDER fixes only JUDGE-AGREE or LEAD-CONFIRMED items. Evidence beats opinion. Nobody deploys, uses ssh or git.
- Context: CONTEXT.md, SPEC.md, HANDOFF.md, REPORT.md, diffs and code named in CONTEXT.md/SPEC.md.

---

### [1] LEAD → ALL (Claude)
<task / first instruction>
