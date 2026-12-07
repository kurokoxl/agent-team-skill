<div align="center">

# agent-team

**One lead agent. A team of cheaper models. Reviewed work, not guesses.**

A skill that turns your agent session into a team lead. It plans the work with you,
then hands the building and reviewing to other models on your PC. They talk in one
shared file until the work passes review.

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Shell: bash](https://img.shields.io/badge/shell-bash%203.2%2B-4EAA25?logo=gnubash&logoColor=white)
![Tests](https://img.shields.io/badge/tests-36%20passing-brightgreen)
![Works with](https://img.shields.io/badge/works%20with-Claude%20Code%20%C2%B7%20agy%20%C2%B7%20Copilot%20%C2%B7%20Codex%20%C2%B7%20Grok-8A2BE2)

[Quick start](#quick-start) · [How it works](#how-it-works) · [Choosing a team](#choosing-a-team) · [When a model fails](#when-a-model-fails) · [Commands](#commands) · [Files](#files)

</div>

---

## Why use it

- **It costs less.** The lead is your strongest (and most expensive) model, so it only plans and checks. Fast, cheap models write and review the code.
- **It makes fewer wrong fixes.** Every review finding must point to a file and line, or a test. A judge checks each finding against the code, and the lead decides anything still in dispute. One model's blind spot does not decide.
- **It does not re-read your project every turn.** Each turn starts from short notes: project facts, the role's own memory, and a handoff from the last agent. Agents then open only the lines they need.
- **You can follow along.** Every step writes a progress line, and the whole discussion is in one Markdown file you can read.
- **It works with what you have.** Any agent can lead, and any installed CLI can fill any role. On a new PC, the lead finds what is installed and helps you pick.

## Quick start

You need bash (Git Bash on Windows) and at least one agent CLI, such as `agy`, `claude`, `copilot`, `codex` or `grok`.

**1. Install the skill** in the skills folder of the agent you lead from.

| Lead agent | macOS / Linux | Windows (PowerShell) |
|---|---|---|
| Claude Code | `~/.claude/skills/agent-team` | `$env:USERPROFILE\.claude\skills\agent-team` |
| Antigravity (`agy`) | `~/.gemini/config/skills/agent-team` | `$env:USERPROFILE\.gemini\config\skills\agent-team` |

```bash
git clone https://github.com/kurokoxl/agent-team-skill ~/.claude/skills/agent-team
```

**2. Set up the team for this PC** (once). See what is installed, then save a team:

```bash
bash <skill_dir>/team.sh detect                 # CLIs found, and their models
bash <skill_dir>/team.sh setup --pc --defaults  # or ROLE=engine:model for each role
```

You can skip this step. The first time you use the skill, the lead runs `detect` and asks you role by role.

**3. Set up each project** (once per project):

```bash
cd your-project
bash <skill_dir>/team.sh init
```

This creates `.agents/team/`, keeps `work/` and the cooldown files out of git (through `.git/info/exclude`), and shows the team in use. Then fill in `.agents/team/knowledge/project.md`: what the project is, how to test and deploy it, and its **non-negotiables**, the safety rules every agent must keep.

**4. Hand over a task:**

```
/agent-team add rate limiting to the login endpoint
```

## How it works

```mermaid
flowchart TD
    O([You, the owner]) -->|requirements, decisions, OKs| L[LEAD<br/>your agent session]
    L -->|plan| B[BUILDER<br/>writes code and tests]
    B --> R[REVIEWER<br/>finds bugs in the diff]
    R --> J[JUDGE<br/>AGREE / DISAGREE / QUESTION<br/>on each finding]
    J -->|disputed?| L
    J -->|agreed items| B
    R -->|PASS| L
    L -->|checks, runs real tests, reports| O
```

When you hand over a task, the lead:

1. Writes `REQUIREMENTS.md` and asks you about the real choices, each with options and a recommendation.
2. Shows you the final scope. Building starts only after your OK.
3. Writes `PLAN.md` and `CONTEXT.md` (a code map and the test commands) for the team.
4. Runs the builder, then the review loop.
5. Checks the result itself, runs the real tests, asks before deploying, and reports back.

### The roles

| Role | Default (`engine:model`) | Job |
|---|---|---|
| LEAD | the agent you are talking to | Gets your requirements, agrees the design with you, plans, runs the team, checks the diff, deploys after your OK |
| BUILDER | `agy:gemini-4-hydrogen-high` | Writes code and tests. Fixes only what the judge agreed or the lead confirmed |
| REVIEWER | `agy:gemini-4-neon-medium` | Reviews the diff, posts findings, gives the final PASS |
| JUDGE | `agy:claude-sonnet-5-5-medium` | Replies to every finding: AGREE, DISAGREE (with evidence) or QUESTION |

These are only the defaults. You can lead from agy and have Claude build, or lead from Claude and have Copilot review.

### The review loop

```
REVIEWER  posts findings F1.1, F1.2 ...  ->  VERDICT: PASS / FAIL
JUDGE     replies per finding: AGREE / DISAGREE <evidence> / QUESTION
LEAD      decides what is still disputed: CONFIRMED or REJECTED
          (skipped when nothing is disputed)
BUILDER   fixes only AGREED or CONFIRMED items and runs the tests
          ... repeat until PASS (2 rounds by default, then the lead decides)
```

If the judge disagrees with a finding or questions it, the loop pauses with `LEAD_DECISION_NEEDED`. The lead checks the code, posts `F1.2: CONFIRMED` or `F1.2: REJECTED`, and runs `team.sh resume`. The builder never argues about findings; it only fixes them. Later rounds check only the new fixes and do not re-audit settled items.

## Choosing a team

The team is saved as `ROLE=engine:model`, for example `REVIEWER=copilot:auto`. There is a default team per PC, and a project can override it.

```bash
team.sh setup --pc BUILDER=agy:gemini-4-hydrogen-high REVIEWER=agy:gemini-4-neon-medium JUDGE=agy:gemini-4-carbon-medium
team.sh setup REVIEWER=copilot:auto      # this project only; other roles follow the PC team
team.sh team                             # what is in use, and where each value came from
```

When the lead asks you to pick, it puts its recommended choice first, with a one-line reason. It follows these rules:

- **Builder:** a fast, low-cost model that writes good code. It runs the most turns.
- **Reviewer:** the strongest reasoning model you have. It decides PASS or FAIL.
- **Judge:** a different model from the reviewer, so one model's blind spots don't decide. The same family is fine; for example, Neon as reviewer and Carbon as judge.
- Don't use the same model as builder and reviewer, and prefer tested engines.

`setup` refuses a CLI that is not installed on this PC, so you pick another one. A model the CLI cannot list is saved with a warning, because some CLIs have no model list.

### Supported CLIs

| Engine | Status | Note |
|---|---|---|
| `agy` | tested | Lists its models |
| `claude` | tested | Models: `haiku`, `sonnet`, `opus` |
| `copilot` | tested | Model: `auto`, or type your own |
| `codex` | untested | Run `codex login` first |
| `grok` | untested | Run `grok login` first. Lists its models |
| `gemini`, `opencode`, `cursor-agent` | untested | Engine lines are there for other PCs |

Engines are defined in `engines.conf`, one line each. To add your own CLI:

```bash
team.sh engine add mycli "-p {prompt} -m {model}" "list:fast smart"
```

The run template can use `{model}`, `{prompt}` and `{timeout}`, or `<stdin` to send the prompt on standard input. `MODELS` is `cmd:<args>` (a command that lists models), `list:<id> <id>...`, or `none` (the default).

## When a model fails

The team never switches models on its own. When a turn fails, you decide what runs instead.

1. A turn fails on a quota message, a missing CLI, an error or a timeout. `team.sh` logs `NEEDS_FALLBACK role=BUILDER engine=agy:... reason=quota` and stops with exit code 4. `discuss` and `resume` also print the command to continue.
2. On a quota failure, it writes `.agents/team/.down_<engine>_<model>`, and that model is skipped for `COOLDOWN_MIN` minutes (360 by default). Delete the file to try it again sooner.
3. The lead asks you what to use: another installed `engine:model`, one you type, or the lead doing that turn itself. It recommends a different engine, because quota limits are usually per account.
4. The lead reruns with `--use engine:model` (or `--use ROLE=engine:model` on `discuss` and `resume`). Your choice is saved in `<task>/.use_<ROLE>` for that task only, and only once the turn succeeds. Your `pc.config` and `team.config` don't change.
5. When the cooldown ends, the main model is tried first again.

If you pass `--use` when nothing failed, it counts as your manual choice and stays for the rest of that task.

A turn that ends without posting to the thread is logged as `NO_POST`, and the loop stops instead of carrying on blindly.

## Commands

```bash
team.sh detect                                                    # installed CLIs and their models
team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model ...]
team.sh team                                                      # team in use (or NO_TEAM_SET / MISSING)
team.sh engine add NAME "RUN" ["MODELS"]                          # add or override an engine
team.sh init                                                      # set up .agents/team/ in this repo
team.sh new     <task_dir> "<topic>"                              # create a task folder
team.sh turn    <task> <ROLE> "<instr>" [full|lite] [--use engine:model]
team.sh discuss <task> [rounds] [--use ROLE=engine:model]...      # review -> judge -> lead -> fix
team.sh resume  <task> [rounds] [--use ROLE=engine:model]...      # continue after the lead decides
team.sh status  <task>                                            # last progress lines, handoff, latest post
team.sh prompt  <task> <ROLE> "<instr>" [full|lite]               # print the exact prompt
```

`lite` mode sends less context. It is for short reply and judge turns.

| Exit code | Meaning |
|---|---|
| 0 | OK |
| 1 | Error, or the agent ended without posting (`NO_POST`) |
| 2 | Wrong usage |
| 3 | `LEAD_DECISION_NEEDED`: the lead must rule on disputed findings |
| 4 | `NEEDS_FALLBACK`: a turn failed, so ask the owner what to use |

### Settings

Settings load in this order, and later ones win: built-in defaults, then the PC file, then the project file, then environment variables.

| Key | Default | What |
|---|---|---|
| `BUILDER`, `REVIEWER`, `JUDGE` | see [the roles](#the-roles) | `engine:model` for each role |
| `TURN_TIMEOUT` | `45m` | Longest time one turn may run |
| `COOLDOWN_MIN` | `360` | Minutes to skip a model after a quota failure |

## Files

**Per PC** in `${AGENT_TEAM_HOME:-~/.agents/team}/`

| Path | What |
|---|---|
| `pc.config` | The default team for all projects |
| `engines.local.conf` | Engines you added with `team.sh engine add` |

**Per project** in `.agents/team/`

| Path | What |
|---|---|
| `team.config` | Optional project team and settings. Empty means "follow the PC team" |
| `knowledge/project.md` | Project facts and non-negotiables |
| `knowledge/INDEX.md` | Map of the topic files, plus recent tasks |
| `knowledge/<topic>.md` | Stable facts about parts of the code, one per bullet |
| `memory/<role>.md` | Each role's own lessons: mistakes, corrections, patterns |

Each knowledge file starts with a freshness stamp, for example `<!-- verified: 3f2a1c9 2026-12-04 | paths: src/auth/ src/api/login.ts -->`. Before every turn, the script compares that commit with git. If the paths have not changed (**FRESH**), agents trust the notes and skip the source. If they changed (**STALE**), agents read only `git diff <sha>..HEAD -- <paths>`. With no stamp (**UNSTAMPED**), agents check before trusting.

**Per task** in `work/<topic>_<date>/`

| File | Written by | What |
|---|---|---|
| `REQUIREMENTS.md` | lead | Goal, scope, decisions with you, done criteria |
| `PLAN.md` | lead | Numbered steps, a role for each, edit scope, required tests |
| `CONTEXT.md` | lead | Code map with file and line ranges, exact test commands |
| `THREAD.md` | everyone | The team's discussion. Only ever appended to |
| `HANDOFF.md` | each agent | Notes for the next agent: done, open, lines touched. 35 lines max |
| `PROGRESS.md` | each agent | One line per event, e.g. `14:02 BUILDER STEP 2 — tests 54/54 pass` |
| `REPORT.md` | builder | Changes and test results |
| `SUMMARY.md` | lead | A 15-line closing note. Later tasks read this, not the old thread |

## Upgrading from the agy-only version

Old projects keep working with no edits.

- An old `BUILDER_MODEL=x` (and the same for `REVIEWER` and `JUDGE`) still works and means `agy:x`. It is read per file, so an old project keeps its own models.
- Old `*_FALLBACK` keys are ignored. A failed turn now asks you instead (see [When a model fails](#when-a-model-fails)).
- `AGY_TIMEOUT` and `AGY_COOLDOWN_MIN` still work as other names for `TURN_TIMEOUT` and `COOLDOWN_MIN`.
- To make an old project follow your PC team, run `team.sh setup --use-pc`. It removes the role keys from the project's `team.config`.

## Rules every agent follows

- The project's non-negotiables come first. Only you can override them.
- Evidence beats opinion: a file and line, or a test.
- Agents never deploy, push, use git, connect to production, or run destructive commands. Only the lead does that, after your OK.
- Agents edit only the scope written in the plan.
- No secrets, tokens or personal data go into notes. The notes may be committed.

## Development

```bash
bash tests/run.sh    # 36 checks, using fake CLIs in tests/fakebin/; no real agent needed
```

`AGENTS.md` has the code map and lessons learned. The design and plan are in `docs/plans/`.

## License

[MIT](LICENSE)
