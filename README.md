# agent-team

A skill that runs a small team of AI models on your code tasks. Your active agent session leads (Claude Code, agy, or any agent), cheaper models build and review, and they argue in writing until the work passes review.

```
            you (owner)
                │  requirements, decisions, approvals
                ▼
        LEAD  — your agent session
        plans · directs · verifies · deploys
                │
     ┌──────────┼──────────────┐
     ▼          ▼              ▼
  BUILDER    REVIEWER        JUDGE
  writes     finds bugs      checks each
  code       in the diff     finding
     └──── THREAD.md (shared channel) ────┘
```

## Why

- **Cheaper.** The lead (an expensive model) plans and checks. Fast, cheap models write and review the code.
- **Fewer wrong fixes.** A reviewer's claim must cite a file and line or a test. A judge checks every finding against the code, and the lead makes the final call on any dispute, so one model's blind spots do not decide.
- **No re-reading the project every turn.** Each turn starts from short notes the team keeps: project facts, the role's own memory, and a handoff note from the previous agent. Agents then open only the few code lines they need.
- **You can follow it.** Every turn logs progress lines, and the whole discussion is in one Markdown file.

## Roles

Defaults — change with `team.sh setup`:

| Role | Default (`engine:model`) | Job |
|---|---|---|
| LEAD | your agent session | Gets your requirements, negotiates design choices with you, writes the plan, runs the team, checks the diff, runs real tests, deploys after your OK |
| BUILDER | `agy:gemini-4-hydrogen-high` | Writes code and tests; fixes only what the judge agreed or the lead confirmed |
| REVIEWER | `agy:gemini-4-neon-medium` | Reviews diffs, posts findings, gives the final PASS |
| JUDGE | `agy:claude-sonnet-5-5-medium` | Replies to every finding: AGREE, DISAGREE (with evidence) or QUESTION |

Set a PC-wide team once with `team.sh setup --pc`, or override per project with `team.sh setup` (saved in `.agents/team/team.config`). Supported CLIs live in `engines.conf` (`agy`, `claude`, `copilot`, `codex`, `grok`, `gemini`, `opencode`, `cursor-agent`), and you can add your own with `team.sh engine add`.

## Install

You need bash (Git Bash on Windows), plus at least one agent CLI (such as `agy`, `claude`, `copilot`, `codex`, or `grok`).

For **Claude Code**:

```bash
# macOS / Linux
git clone https://github.com/kurokoxl/agent-team-skill ~/.claude/skills/agent-team
```

```powershell
# Windows
git clone https://github.com/kurokoxl/agent-team-skill "$env:USERPROFILE\.claude\skills\agent-team"
```

For **Antigravity (`agy`)**:

```bash
# macOS / Linux
git clone https://github.com/kurokoxl/agent-team-skill ~/.gemini/config/skills/agent-team
```

```powershell
# Windows
git clone https://github.com/kurokoxl/agent-team-skill "$env:USERPROFILE\.gemini\config\skills\agent-team"
```

Check which CLIs and models are on this PC, then set up your PC team once:

```bash
bash <skill_dir>/team.sh detect
bash <skill_dir>/team.sh setup --pc --defaults
```

Then set it up once in each project:

```bash
cd your-project
bash <skill_dir>/team.sh init
```

This creates `.agents/team/` (with a comment-only `team.config` that inherits your PC team), adds `work/` and `.agents/team/.down_*` to `.git/info/exclude`, and runs `team.sh team`. Fill in `.agents/team/knowledge/project.md` with what the project is, how to test it, how to deploy it, and its **non-negotiables**: the safety rules every agent must keep.

## Use

Ask your agent:

```
/agent-team add rate limiting to the login endpoint
```

If no team is set yet (`NO_TEAM_SET` or `MISSING`), the lead runs `team.sh detect` and helps you pick models role by role. Then the lead:

1. Writes `REQUIREMENTS.md` and asks you about the real choices, giving options and a recommendation.
2. Shows you the final scope. Building starts only after your OK.
3. Writes `PLAN.md` and `CONTEXT.md` (a code map and test commands) for the agents.
4. Runs the builder, then the review loop.
5. Checks the result itself, runs the real tests, asks before deploying, and reports back.

### The review loop

```
REVIEWER  posts findings F1.1, F1.2 ... -> VERDICT: PASS / FAIL
JUDGE     replies per finding: AGREE / DISAGREE <evidence> / QUESTION
LEAD      (main chat) takes the final decision on what is still disputed:
          CONFIRMED or REJECTED per finding   (skipped if nothing is disputed)
BUILDER   fixes only AGREED or CONFIRMED items, runs the tests
          ... repeat until PASS (default max 2 rounds, then the lead decides)
```

If the judge disagrees with or questions any finding, the loop pauses with `LEAD_DECISION_NEEDED` (exit 3). The lead checks the code, posts `F1.2: CONFIRMED` or `F1.2: REJECTED`, and runs `team.sh resume`. The builder never argues findings; it only fixes.

Rounds after the first check only the new fixes. They do not re-audit settled items.

## Files

### Per PC: `${AGENT_TEAM_HOME:-~/.agents/team}/`

| Path | What |
|---|---|
| `pc.config` | Default team for all projects (`BUILDER=engine:model`, `REVIEWER=...`, `JUDGE=...`) |
| `engines.local.conf` | Custom or overridden engines added via `team.sh engine add` |

### Per project: `.agents/team/`

| Path | What |
|---|---|
| `knowledge/INDEX.md` | Map of the topic files, plus a list of recent tasks |
| `knowledge/project.md` | Project facts and non-negotiables |
| `knowledge/<topic>.md` | Stable facts about parts of the code, one fact per bullet |
| `memory/<role>.md` | Each role's own lessons: mistakes, corrections, patterns |
| `team.config` | Optional per-project overrides for models and timeouts |

Each knowledge file starts with a freshness stamp:

```
<!-- verified: 3f2a1c9 2026-12-04 | paths: src/auth/ src/api/login.ts -->
```

Before every turn the script compares that commit with git:

- **FRESH**: the paths have not changed, so agents trust the notes and skip the source files.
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
team.sh detect                                                           # list engines, binaries, and models
team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]     # save PC or project team
team.sh team                                                             # print active team (or NO_TEAM_SET / MISSING)
team.sh engine add NAME "RUN" ["MODELS"]                                 # add or override an engine in engines.local.conf
team.sh init                                                             # set up .agents/team/ in this repo
team.sh new     <task_dir> "<topic>"                                     # scaffold a task folder
team.sh turn    <task> <ROLE> "<instr>" [full|lite] [--use engine:model] # run one agent turn
team.sh discuss <task> [rounds] [--use ROLE=engine:model]...             # review -> judge -> (lead decides) -> fix
team.sh resume  <task> [rounds] [--use ROLE=engine:model]...             # after lead decided: fix, then continue
team.sh status  <task>                                                   # last progress lines + handoff + latest post
team.sh prompt  <task> <ROLE> "<instr>" [full|lite]                      # print the exact prompt
```

`lite` mode is for short reply and judge turns. It sends less context.
For `engine add`, `MODELS` is `cmd:<args>`, `list:<id> <id>...`, or `none` (default `none`).

## Fallback when a model is unavailable

1. If a turn fails (`quota`, `missing`, `error`, or `timeout`), `team.sh` logs `NEEDS_FALLBACK` and exits with code 4 (for `discuss`/`resume`, it also prints `continue: team.sh resume ...`).
2. On quota errors, `team.sh` writes `.agents/team/.down_<engine>_<model>` and skips that model for `COOLDOWN_MIN` (default `360` minutes). Delete the file to retry sooner.
3. The lead asks you which other found `engine:model` to use (or if the lead should run that turn itself) and reruns with `--use engine:model` or `continue: team.sh resume ...`.
4. The choice is saved in `<task>/.use_<ROLE>` for that task only, without changing your `pc.config` or `team.config`.

A turn that ends without posting to the thread is logged as `NO_POST`, and the loop stops instead of continuing blindly.

## Rules every agent follows

- The project's non-negotiables come first. Only the owner can override them.
- Evidence beats opinion: a file and line, or a test.
- Agents never deploy, push, use git, ssh into production, or run destructive commands. Only the lead does that, after your OK.
- Edit only the scope written in the spec.
- Never write secrets, tokens or personal data into notes. The notes may be committed.

## License

MIT
