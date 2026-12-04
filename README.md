# agent-team

A [Claude Code](https://claude.com/claude-code) skill that runs a small team of AI models on your code tasks. Claude leads, cheaper models do the building and reviewing, and they argue with each other in writing until the work passes review.

```
            you (owner)
                │  requirements, decisions, approvals
                ▼
        LEAD  — Claude Code session
        plans · directs · verifies · deploys
                │
     ┌──────────┼──────────────┐
     ▼          ▼              ▼
  BUILDER    REVIEWER        JUDGE
  Hydrogen   Neon            Sonnet
  writes     finds bugs      checks each
  code       in the diff     finding
     └──── THREAD.md (shared channel) ────┘
```

## Why

- **Cheaper.** The lead (an expensive model) plans and checks. Fast, cheap models write and review the code.
- **Fewer wrong fixes.** A reviewer's claim must cite a file and line or a test. A judge from a different model family checks every finding against the code, and the lead makes the final call on any dispute, so one model's blind spots don't decide.
- **No re-reading the project every turn.** Each turn starts from short notes the team keeps: project facts, the role's own memory, and a handoff note from the previous agent. Agents then open only the few code lines they need.
- **You can follow it.** Every turn logs progress lines, and the whole discussion is in one Markdown file.

## Roles

| Role | Default model | Fallback | Job |
|---|---|---|---|
| LEAD | your Claude Code session | — | Gets your requirements, negotiates design choices with you, writes the plan, runs the team, checks the diff, runs real tests, deploys after your OK |
| BUILDER | `gemini-4-hydrogen-high` (agy) | Claude `haiku` | Writes code and tests; fixes only what the judge agreed or the lead confirmed |
| REVIEWER | `gemini-4-neon-medium` (agy) | Claude `sonnet` | Reviews diffs, posts findings, gives the final PASS |
| JUDGE | `claude-sonnet-5-5-medium` (agy) | Claude `sonnet` | Replies to every finding: AGREE, DISAGREE (with evidence) or QUESTION |

Change models per project in `.agents/team/team.config`. When agy hits its quota, the turn falls back to the Claude Code CLI automatically, and agy is skipped for 6 hours.

## Install

You need bash (Git Bash on Windows), plus [Antigravity CLI](https://antigravity.google) (`agy`) and/or the Claude Code CLI, logged in.

```bash
# macOS / Linux
git clone https://github.com/kurokoxl/agent-team-skill ~/.claude/skills/agent-team
```

```powershell
# Windows
git clone https://github.com/kurokoxl/agent-team-skill "$env:USERPROFILE\.claude\skills\agent-team"
```

Then set it up once in each project:

```bash
cd your-project
bash ~/.claude/skills/agent-team/team.sh init
```

This creates `.agents/team/` and adds `work/` to `.git/info/exclude`. Fill in `.agents/team/knowledge/project.md` with what the project is, how to test it, how to deploy it, and its **non-negotiables**: the safety rules every agent must keep.

## Use

In Claude Code:

```
/agent-team add rate limiting to the login endpoint
```

The lead then:

1. Writes `REQUIREMENTS.md` and asks you about the real choices, giving options and a recommendation.
2. Shows you the final scope. Building starts only after your OK.
3. Writes `PLAN.md` and `CONTEXT.md` (a code map and test commands) for the agents.
4. Runs the builder, then the review loop.
5. Checks the result itself, runs the real tests, asks before deploying, and reports back.

### The review loop

```
REVIEWER  posts findings F1.1, F1.2 … → VERDICT: PASS / FAIL
JUDGE     replies per finding: AGREE / DISAGREE <evidence> / QUESTION
LEAD      (main chat) takes the final decision on what is still disputed:
          CONFIRMED or REJECTED per finding   (skipped if nothing is disputed)
BUILDER   fixes only AGREED or CONFIRMED items, runs the tests
          … repeat until PASS (default max 2 rounds, then the lead decides)
```

If the judge disagrees with or questions any finding, the loop pauses (`LEAD_DECISION_NEEDED`). The lead checks the code, posts `F1.2: CONFIRMED` or `F1.2: REJECTED`, and runs `team.sh resume`. The builder never argues findings; it only fixes.

Rounds after the first check only the new fixes. They don't re-audit settled items.

## Files

### Per project: `.agents/team/`

| Path | What |
|---|---|
| `knowledge/INDEX.md` | Map of the topic files, plus a list of recent tasks |
| `knowledge/project.md` | Project facts and non-negotiables |
| `knowledge/<topic>.md` | Stable facts about parts of the code, one fact per bullet |
| `memory/<role>.md` | Each role's own lessons: mistakes, corrections, patterns |
| `team.config` | Models and timeouts |

Each knowledge file starts with a freshness stamp:

```
<!-- verified: 3f2a1c9 2026-12-04 | paths: src/auth/ src/api/login.ts -->
```

Before every turn the script compares that commit with git:

- **FRESH**: the paths haven't changed, so agents trust the notes and skip the source files.
- **STALE**: the paths have changed, so agents only look at `git diff <sha>..HEAD -- <paths>`.
- **UNSTAMPED**: no stamp, so agents verify before trusting.

### Per task: `work/<topic>_<date>/`

| File | Written by | What |
|---|---|---|
| `REQUIREMENTS.md` | lead | Goal, scope, decisions with you, done-criteria |
| `PLAN.md` | lead | Numbered steps, a role per step, edit scope, required tests |
| `CONTEXT.md` | lead | Code map with file and line ranges, exact test commands |
| `THREAD.md` | everyone | The team's discussion; only appended to |
| `HANDOFF.md` | each agent | The baton for the next agent: done, open, lines touched, what to skip. Overwritten each turn, 35 lines max |
| `PROGRESS.md` | each agent | One line per event: `14:02 BUILDER STEP 2 — tests 54/54 pass` |
| `REPORT.md` | builder | Changes and test results |
| `SUMMARY.md` | lead | 15-line closeout. Later tasks read this, never the old thread |

## Commands

```bash
team.sh init                                         # set up .agents/team/ in this repo
team.sh new     <task_dir> "<topic>"                 # scaffold a task folder
team.sh turn    <task_dir> <ROLE> "<instr>" [full|lite]   # run one agent turn
team.sh discuss <task_dir> [rounds]                  # review → judge → (lead decides disputes) → fix
team.sh resume  <task_dir> [rounds]                  # after the lead decided: fix, then continue
team.sh status  <task_dir>                           # last progress lines + handoff + latest post
team.sh prompt  <task_dir> <ROLE> "<instr>" [full|lite]   # print the exact prompt
```

`lite` mode is for short reply and judge turns. It sends less context.

## Token budget

- About 8.5 KB of context is pasted into each prompt, with caps per file. A typical full prompt is around 4–5 KB.
- Agents are told what **not** to open: `SKILL.md`, logs, other roles' memory, other task folders.
- Source reads are capped at 150 lines unless the spec asks for a whole file.
- The lead is pulled in only when the judge disagrees with or questions a finding; otherwise the builder fixes straight away.
- Only the reviewer (on PASS) and the lead (at closeout) write to the shared knowledge, so it stays curated.

## Fallback when a model is unavailable

1. agy fails with a quota or rate-limit error. The script writes `.agents/team/.agy_down_<model>` and skips agy for that model for `AGY_COOLDOWN_MIN` (default 360). Delete the file to retry sooner.
2. It then runs the turn with the Claude Code CLI, passing the prompt on stdin.
3. If the CLI isn't installed or logged in, the log shows `FALLBACK_NEEDS_LEAD role=<ROLE> model=<m>`. The lead then runs that turn as a Claude Code subagent with the same prompt (`team.sh prompt …`).

A turn that ends without posting to the thread is logged as `NO_POST`, and the loop stops instead of continuing blindly.

## Rules every agent follows

- The project's non-negotiables come first. Only the owner can override them.
- Evidence beats opinion: a file and line, or a test.
- Agents never deploy, push, use git, ssh into production, or run destructive commands. Only the lead does that, after your OK.
- Edit only the scope written in the spec.
- Never write secrets, tokens or personal data into notes. The notes may be committed.

## License

MIT
