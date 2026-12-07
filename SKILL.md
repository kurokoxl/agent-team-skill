---
name: agent-team
description: Run a multi-model agent team on any code project using any supported agent CLI (agy, claude, copilot, codex, grok, gemini, opencode, cursor-agent, or custom). You lead (requirements, decisions with the owner, plan, supervision, deploy), while BUILDER, REVIEWER, and JUDGE talk in THREAD.md, log progress, and keep per-role memory and project knowledge. Use when the user says "use the team", "build with hydrogen", "review with neon", "judge the review", or hands over a code task to delegate.
---

# Agent team (any project)

## Roles and defaults

| Role | Default (`engine:model`) | Job |
|---|---|---|
| LEAD | you, the agent reading this (Claude Code, agy, or any agent) | Requirements, decisions with the owner, plan, direct, supervise, verify, deploy, report |
| BUILDER | `agy:gemini-4-hydrogen-high` | Writes code and tests; fixes only findings JUDGE agreed or LEAD confirmed (never argues findings) |
| REVIEWER | `agy:gemini-4-neon-medium` | Reviews diffs for correctness/safety, posts findings + VERDICT |
| JUDGE | `agy:claude-sonnet-5-5-medium` | Replies to every finding: AGREE / DISAGREE: <evidence> / QUESTION |

These are defaults, not the only allowed models. Models are set per PC in `${AGENT_TEAM_HOME:-$HOME/.agents/team}/pc.config` and overridden per project in `.agents/team/team.config`.

## Team setup (before the first task)
1. Run `bash <skill_dir>/team.sh team`.
2. If it prints `NO_TEAM_SET` or `MISSING`, run `bash <skill_dir>/team.sh detect`.
3. Ask the owner role by role (no fallback question), using your question tool if you have one, else ask in chat. Offer three choices:
   - The `engine:model` options found by `team.sh detect` (help the owner choose using the rules below).
   - "type your own" (must be found on this PC; if `team.sh setup` prints `SETUP_REFUSED`, ask again).
   - "use defaults" (run `bash <skill_dir>/team.sh setup --pc --defaults`; ask only the roles it prints `ASK role=` for).
4. Save the PC team with `bash <skill_dir>/team.sh setup --pc ROLE=engine:model ...`.
5. To set a team for one project only (or when the owner asks), run `bash <skill_dir>/team.sh setup ROLE=engine:model ...` without `--pc`. To make an old project follow the PC team, run `bash <skill_dir>/team.sh setup --use-pc`. To register another CLI, run `bash <skill_dir>/team.sh engine add NAME "RUN" ["MODELS"]` (`MODELS` is `cmd:<args>`, `list:<id> <id>...`, or `none`, default `none`).

### Helping the owner choose
In every setup question and every `NEEDS_FALLBACK` question, put your recommended `engine:model` first, marked `(Recommended)`, with a one-line reason. Add a short note on the other options (for example, "faster, cheaper" or "strongest reviewer here, but slower"). Pick only from what `team.sh detect` found:
- **BUILDER:** a fast, low-cost model that writes code well. It runs the most turns.
- **REVIEWER:** the strongest reasoning model found. It decides PASS or FAIL.
- **JUDGE:** a different model than the REVIEWER, so one model's blind spots do not decide. Same family is fine (for example, Neon reviewer and Carbon judge); a different family is a plus, not a must.
- Avoid the same model for BUILDER and REVIEWER.
- Prefer `tested` engines over `untested` ones.
- For a fallback, prefer a different engine than the one that failed (quota limits are usually per engine or account).
- If you do not know a model, say "I don't know this model" and do not guess its strength.

## On `NEEDS_FALLBACK` (exit 4) and `NO_POST`
- When a turn fails (`quota`, `missing`, `error`, or `timeout`), `team.sh` logs `NEEDS_FALLBACK role=<ROLE> engine=<e:m> reason=<reason>` and exits with code 4. On quota failure, it also touches `.agents/team/.down_<engine>_<model>` and skips that model for `COOLDOWN_MIN` (default `360` minutes; delete the file to retry early).
- Ask the owner (your question tool if you have one, else ask in chat) with three choices:
  1. Other found `engine:model` options (follow "Helping the owner choose").
  2. Type one (must be found, else ask again).
  3. "lead does this turn" — run the turn yourself (a subagent if you have one, else do it yourself in that role) using `bash <skill_dir>/team.sh prompt <task> <ROLE> "<instr>" [full|lite]`.
- Rerun with `bash <skill_dir>/team.sh turn <task> <ROLE> "<instr>" [full|lite] [--use engine:model]`, or with the printed `continue: team.sh resume ...` command (`team.sh resume <task> [rounds] [--use ROLE=engine:model]...`). The choice is saved in `<task>/.use_<ROLE>` for that task only. Do not save it to `pc.config` or `team.config` unless the owner asks.
- If a turn ends without appending to `THREAD.md`, `team.sh` logs `NO_POST` and exits 1.

## First time in a project
`bash <skill_dir>/team.sh init` — creates `.agents/team/` (knowledge `INDEX.md` + `project.md`, role memory files, comment-only `team.config`), adds `work/` and `.agents/team/.down_*` to `.git/info/exclude`, and runs `team.sh team`. Then LEAD fills `.agents/team/knowledge/project.md`: what the project is, layout + Code map, how to test, how to deploy, and **non-negotiables** (safety rules every agent must keep).

## LEAD's job: direct, orchestrate, supervise, guide (LEAD does not write the feature code)
1. **Requirements** — take them from the owner. Write `<task>/REQUIREMENTS.md`: goal, in scope, out of scope, safety constraints, done-criteria.
2. **Negotiate build decisions with the owner** — for each real choice (approach, scope, risk, off-switch, rollout) give 2–3 options with a recommendation and trade-off, ask (your question tool if you have one, else ask in chat), record answers in `REQUIREMENTS.md -> Decisions` with the date. Do not invent requirements; state obvious defaults instead of asking.
3. **Confirm what will be built** — show the owner the final scope + done-criteria; build starts after the owner's OK (urgent live incident: state the plan and go; owner can stop it).
4. **Plan & context for the agents** — `<task>/PLAN.md` (numbered steps, role per step, files + edit scope, required tests, order/dependencies, done-criteria per step), `SPEC.md` (detail), and optional `<task>/CONTEXT.md` (knowledge files to read, target code map `file:lines`, exact test commands, 3–5 task constraints) so agents do not re-grep the repo.
5. **Direct** — start turns with `team.sh`; post LEAD guidance in `THREAD.md` when an agent drifts, is blocked, or a decision changes.
6. **Supervise** — run `bash <skill_dir>/team.sh status work/<task>` after each turn (shows tail of `PROGRESS.md`, `HANDOFF.md`, and latest `THREAD.md` post); verify findings before acting (or have JUDGE rule); check diffs yourself; run the real tests; ask the owner before deploy/irreversible steps; deploy; report in a few short lines. Escalate anything that changes scope, risk or cost.

## Task flow
1. `bash <skill_dir>/team.sh new work/<topic>_<yyyymmdd> "<topic>"` — creates `PROGRESS.md`, `THREAD.md`, `HANDOFF.md`, and `CONTEXT.md`. LEAD fills `REQUIREMENTS.md`, `PLAN.md`, `CONTEXT.md` (optional for tiny tasks), `SPEC.md`, and the first LEAD post in `THREAD.md`. Keep copies of any external/server files in the task folder, plus a `base/` copy for diffs.
2. Build: `bash <skill_dir>/team.sh turn work/<task> BUILDER "Implement PLAN.md step 1 per SPEC.md. Write REPORT.md."` (run in background).
3. Review loop: `bash <skill_dir>/team.sh discuss work/<task> [rounds=2]` (background). Per round: REVIEWER posts findings + VERDICT (PASS ends) -> JUDGE replies per finding AGREE / DISAGREE: <evidence> / QUESTION (`lite`) -> if any DISAGREE/QUESTION the loop stops with `LEAD_DECISION_NEEDED` (exit 3): LEAD verifies, posts `F<id>: CONFIRMED` or `F<id>: REJECTED` per disputed ID in `THREAD.md`, then runs `team.sh resume work/<task>` -> BUILDER fixes JUDGE-AGREE + LEAD-CONFIRMED items -> next round re-reviews only the fixes. No disputes -> BUILDER fixes the AGREE items straight away. Max rounds reached -> LEAD decides.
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
