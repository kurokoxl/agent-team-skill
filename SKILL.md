---
name: agent-team
description: Run a multi-model agent team on any code project — Claude leads (requirements, decisions with the owner, plan, supervision, deploy), Hydrogen builds, Neon reviews, Sonnet judges disputes. Agents talk to each other in a shared THREAD.md, log progress, keep per-role memory and a sorted per-project knowledge base, and fall back to Claude Code models when agy quota runs out. Use when the user says "use the team", "build with hydrogen", "review with neon", "judge the review", or hands over a code task to delegate.
---

# Agent team (any project)

## Roles and models

| Role | Primary (agy) | Fallback (agy quota out / agy fails) | Job |
|---|---|---|---|
| LEAD | you (this Claude Code session) | — | Requirements, decisions with the owner, plan, direct, supervise, verify, deploy, report |
| BUILDER | `gemini-4-hydrogen-high` | Claude Code `haiku` | Writes code + tests; fixes only findings JUDGE agreed or LEAD confirmed (never argues findings) |
| REVIEWER | `gemini-4-neon-medium` | Claude Code `sonnet` | Reviews diffs for correctness/safety, posts findings + VERDICT |
| JUDGE | agy `claude-sonnet-5-5-medium` | Claude Code `sonnet` | Replies to every finding: AGREE / DISAGREE: <evidence> / QUESTION |

Models are overridable in `.agents/team/team.config` (created by `init`). `team.sh` finds `agy` and `claude` on PATH or in their default install folders (override with env `AGY=` / `CLAUDE=`).
Fallback: agy non-zero exit (or quota/rate-limit text with no post written) → Claude Code CLI with the fallback model (prompt passed via stdin). When agy fails with quota/rate-limit text, `team.sh` touches `.agents/team/.agy_down_<model>` and skips agy for `AGY_COOLDOWN_MIN=360` minutes (`rm` the file to retry early). If a turn ends without appending to `THREAD.md`, `team.sh` logs `NO_POST role=<ROLE>` and returns 1. If the Claude CLI is not logged in, the log shows `FALLBACK_NEEDS_LEAD role=<ROLE> model=<m>`: LEAD runs that turn with the Agent tool (`team.sh prompt <task> <ROLE> "<instr>" [full|lite]`). Permanent fix: run `claude` once in a terminal and log in.

## First time in a project
`bash <skill_dir>/team.sh init` — creates `.agents/team/` (knowledge `INDEX.md` + `project.md`, role memory files, `team.config`) and adds `work/` and `.agents/team/.agy_down_*` to `.git/info/exclude`. Then LEAD fills `.agents/team/knowledge/project.md`: what the project is, layout + Code map, how to test, how to deploy, and **non-negotiables** (safety rules every agent must keep).

## LEAD's job: direct, orchestrate, supervise, guide (LEAD does not write the feature code)
1. **Requirements** — take them from the owner. Write `<task>/REQUIREMENTS.md`: goal, in scope, out of scope, safety constraints, done-criteria.
2. **Negotiate build decisions with the owner** — for each real choice (approach, scope, risk, off-switch, rollout) give 2–3 options with a recommendation and trade-off, ask (AskUserQuestion), record answers in `REQUIREMENTS.md → Decisions` with the date. Don't invent requirements; state obvious defaults instead of asking.
3. **Confirm what will be built** — show the owner the final scope + done-criteria; build starts after the owner's OK (urgent live incident: state the plan and go; owner can stop it).
4. **Plan & context for the agents** — `<task>/PLAN.md` (numbered steps, role per step, files + edit scope, required tests, order/dependencies, done-criteria per step), `SPEC.md` (detail), and optional `<task>/CONTEXT.md` (knowledge files to read, target code map `file:lines`, exact test commands, 3–5 task constraints) so agents do not re-grep the repo.
5. **Direct** — start turns with `team.sh`; post LEAD guidance in `THREAD.md` when an agent drifts, is blocked, or a decision changes.
6. **Supervise** — run `bash <skill_dir>/team.sh status work/<task>` after each turn (shows tail of `PROGRESS.md`, `HANDOFF.md`, and latest `THREAD.md` post); verify findings before acting (or have JUDGE rule); check diffs yourself; run the real tests; ask the owner before deploy/irreversible steps; deploy; report in a few short lines. Escalate anything that changes scope, risk or cost.

## Task flow
1. `bash <skill_dir>/team.sh new work/<topic>_<yyyymmdd> "<topic>"` — creates `PROGRESS.md`, `THREAD.md`, `HANDOFF.md`, and `CONTEXT.md`. LEAD fills `REQUIREMENTS.md`, `PLAN.md`, `CONTEXT.md` (optional for tiny tasks), `SPEC.md`, and the first LEAD post in `THREAD.md`. Keep copies of any external/server files in the task folder, plus a `base/` copy for diffs.
2. Build: `bash <skill_dir>/team.sh turn work/<task> BUILDER "Implement PLAN.md step 1 per SPEC.md. Write REPORT.md."` (run in background).
3. Review loop: `bash <skill_dir>/team.sh discuss work/<task> [rounds=2]` (background). Per round: REVIEWER posts findings + VERDICT (PASS ends) → JUDGE replies per finding AGREE / DISAGREE: <evidence> / QUESTION (`lite`) → if any DISAGREE/QUESTION the loop stops with `LEAD_DECISION_NEEDED` (exit 3): LEAD verifies, posts `F<id>: CONFIRMED` or `F<id>: REJECTED` per disputed ID in THREAD.md, then runs `team.sh resume work/<task>` → BUILDER fixes JUDGE-AGREE + LEAD-CONFIRMED items → next round re-reviews only the fixes. No disputes → BUILDER fixes the AGREE items straight away. Max rounds reached → LEAD decides.
4. LEAD verifies, tests, gets owner OK, deploys, reports.
5. **Closeout (LEAD, after owner OK/deploy)**: write `<task>/SUMMARY.md` (`<= 15 lines`: what changed + `file:lines`, tests run, decisions, known gaps, lessons); merge settled durable facts into `.agents/team/knowledge/*.md` (refresh verified stamps); add one line to `INDEX.md` `## Recent tasks`. Future tasks read `SUMMARY.md`, never old `THREAD.md`.

## Progress log (every agent, every turn)
`<task>/PROGRESS.md`, one line per event: `<HH:MM> <ROLE> <STARTED|STEP|DONE|BLOCKED|QUESTION> <plan step #> — <what>`. STARTED at turn start, STEP per milestone (file edited, test + result), DONE or BLOCKED (with reason) at the end. End every `DONE` line with `| opened: <file:lines, ...>` so LEAD can audit re-reading. LEAD answers QUESTION/BLOCKED in `THREAD.md`. Raw model output goes to `<task>/discuss.log`.

## Memory, handoff, and knowledge
- `.agents/team/knowledge/INDEX.md` — sorted map of topic files + `## Recent tasks` (`SUMMARY.md` digests).
- Topic files (`templates/topic.md`, `<= 80 lines`) — start with `<!-- verified: <sha|none> <YYYY-MM-DD> | paths: <p1 p2|none> -->`, followed by `Entry points & symbols`, `Invariants & contracts`, and `Gotchas & past bugs`. `team.sh` runs `knowledge_status()` automatically: `FRESH` (trust notes, skip source files), `STALE` (inspect only `git diff <sha>..HEAD -- <paths>` or uncommitted `git diff`), `UNSTAMPED` (verify or any git error), or `STAMP=none (manual/external)`. Refresh the stamp after verifying.
- `.agents/team/memory/<role>.md` (`<= 40 lines`) — each role's own lessons; merge or prune when adding.
- **Write gate**: `.agents/team/knowledge/*.md` is written ONLY by REVIEWER on `VERDICT: PASS` or by LEAD at closeout. All other turns list durable code facts under `Knowledge candidates:` in `<task>/HANDOFF.md`.
- `<task>/HANDOFF.md` (`<= 35 lines`) — overwritten every turn (`Updated by`, `Last THREAD post`, open/settled IDs, touched `file:lines`, last test run, look-at/skip, knowledge candidates). `team.sh` inlines `project.md`, own memory, `HANDOFF.md`, and (`full` only) `INDEX.md` up to `<= ~8.5 KB` total — do not re-read inlined files. Read `THREAD.md` only from `HANDOFF.md` `Last THREAD post` onward (or from the latest LEAD post if placeholder/stale).
- Never write secrets, passwords, tokens, personal or customer data into any of these files.

## Rules (all agents)
- The project's non-negotiables in `.agents/team/knowledge/project.md` override everything except the owner.
- Do NOT open: `SKILL.md`, `discuss.log`, other roles' memory files, other task folders, or `base/` (unless instructed or cited in `SPEC.md`). Source reads: grep first, `<= 150 lines` per read (not diffs/task docs) unless `SPEC.md` asks for a full file.
- Agents never deploy, push, ssh into production, or run destructive commands. Edit only the scope in `SPEC.md`.
- Evidence beats opinion (`file:line` or a test). LEAD never forwards a finding to BUILDER without checking it or a JUDGE ruling.
- `THREAD.md` is the team's channel and log; owner posts override everyone.
