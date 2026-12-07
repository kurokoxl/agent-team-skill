# Portable team setup — design

Date: 2026-12-06. Branch: `feat/portable-team`. Status: draft for owner approval.

## Why

Today the team only works one way. `team.sh` always runs `agy` and falls back to `claude`, the models are fixed in `team.sh:18-20`, and `SKILL.md` assumes the lead is Claude Code. Moving to another PC, or leading from agy instead of Claude, breaks it or needs hand edits.

The owner wants:
- On a new PC, the skill finds the agent CLIs that are installed, shows their models, and asks which agent and model each role uses. The owner can also type an agent that was not found, or just take the default team.
- A default team per PC, plus a command to set a different team for one project.
- Any lead. If the owner talks to agy, agy is the lead and can still give the writing to Claude, and the same works the other way round.

## Goals

- `team.sh detect` lists the installed CLIs and their models.
- The lead asks the owner role by role, then saves the answers with `team.sh setup`.
- A PC default team, and a project team that overrides it.
- Any engine for any role, including the same CLI as the lead.
- Existing projects keep working with no edits.

## Non-goals

- No questions asked by `team.sh` itself in the terminal. Agents run the shell with no keyboard input, so the lead asks.
- No automatic "best model" choice. The owner picks; defaults exist.
- No setting for the lead. The lead is whoever reads `SKILL.md`.
- No change to the review loop, `THREAD.md`, `HANDOFF.md`, knowledge or memory.

## Anti-goals (failure even if it "works")

- An existing `team.config` stops working or silently runs different models.
- A role runs a different engine or model than the owner picked, except the fallback the owner also picked. If the chosen CLI is missing, stop and say so.
- The lead has to read a long file or run many commands just to start a task.

## Approaches considered

- **A. The lead asks, and `team.sh` detects and saves. (Picked by the owner.)** Works inside any agent and uses its question box.
- B. `team.sh setup` asks in the terminal. Rejected: there is no keyboard input when an agent runs it.
- C. Both. Rejected for now: two ways to ask means double the upkeep.

## Facts checked on this PC (2026-12-06)

| CLI | Found | Headless run (from `--help`) | Model list |
|---|---|---|---|
| agy | `~/AppData/Local/agy/bin/agy` | `agy --model M -p PROMPT --print-timeout T --add-dir . --dangerously-skip-permissions` (today's `team.sh:139`) | `agy models` (id, tab, label). 20 models, including Claude Sonnet and Opus |
| claude | **not found** on PATH or at the `team.sh:32` path | `claude -p --model M --dangerously-skip-permissions --add-dir .`, prompt on stdin (`team.sh:153`) | no list command: aliases `haiku`, `sonnet`, `opus` |
| copilot | npm global, 1.0.121 | `copilot -p PROMPT --model M --allow-all --add-dir .` | no list command seen: `auto`, plus type your own |
| codex | npm global, 0.130.0 | `codex exec -m M -C . --dangerously-bypass-approvals-and-sandbox` (prompt as arg or stdin; builder confirms) | no list command: type your own |
| grok | `~/.grok/bin/grok`, 1.0.46 | `grok -p PROMPT -m M` plus a no-prompt permission flag (builder confirms which one) | `grok models` |

`gemini`, `opencode` and `cursor-agent` are not on this PC. They get engine lines marked `untested` so other PCs can use them.

Permissions stay as today: every engine runs with its "no prompts" flag, because a headless turn cannot answer a prompt. The project's non-negotiables and the role rules in the prompt still apply.

## Design

### 1. Engines file: `engines.conf` (in the skill folder)

One line per CLI. It says how to find the CLI, how to run one turn, and how to list models. Adding a CLI means adding one line, not changing code. A "type your own" agent the owner adds goes into `~/.agents/team/engines.local.conf`, which uses the same format and is read after the built-in file.

Each line holds:
- the engine name, such as `agy`;
- the binary names and extra install paths to search (today's `find_bin` paths move here);
- the run template, with `{model}`, `{prompt}` (or stdin) and `{timeout}`;
- the model list command, or a fixed list, or `none`;
- `tested` or `untested`.

The exact line syntax is the builder's call. It must be readable by bash with no extra tools, and the prompt must never pass through `eval` (the prompt holds file text).

### 2. Role settings: `engine:model`

New config keys:

```
BUILDER=agy:gemini-4-hydrogen-high
REVIEWER=agy:gemini-4-neon-medium
JUDGE=agy:claude-sonnet-5-5-medium
TURN_TIMEOUT=45m
COOLDOWN_MIN=360
```

- The value is split on the first `:`, so model ids may contain `/` or `:`.
- **No fallback in config (owner decision).** A fallback is not fixed and is not always needed. When a turn fails, the lead asks the owner what to use (section 4).
- **Old format still works:** `BUILDER_MODEL=x` with no `BUILDER=` means `agy:x`. Old `*_FALLBACK` keys are ignored: a failed turn now asks instead of quietly using them. `AGY_TIMEOUT` and `AGY_COOLDOWN_MIN` are read as aliases.
- Load order, where later wins: built-in defaults in `team.sh`, then `~/.agents/team/pc.config` (PC team), then `.agents/team/team.config` (project team), then environment variables.

### 3. Commands

| Command | What it does |
|---|---|
| `team.sh detect` | For each engine: found path or `MISSING`, and its models (live list, or the known list marked `known`, or `type your own`). Short output the lead can read in one go. |
| `team.sh setup --pc ROLE=engine:model ...` | Writes the PC team to `~/.agents/team/pc.config`. |
| `team.sh setup ROLE=engine:model ...` | Writes the project team to `.agents/team/team.config` (keys given only; others inherit from the PC). |
| `team.sh setup [--pc] --defaults` | Writes the default team. |
| `team.sh engine add <name> "<run template>" ["<models cmd>"]` | Adds a "type your own" CLI to `engines.local.conf`. |
| `team.sh team` | Shows the team in use: role, engine:model, where each came from (default, PC or project), and `MISSING` if a CLI is not found. Prints `NO_TEAM_SET` when neither config exists. |
| `team.sh turn ... --use engine:model` (also on `discuss` and `resume`, as `--use ROLE=engine:model`) | Runs with a replacement engine for this task only. |

`setup` refuses an engine that is not found on this PC (owner decision: "if it's not available he has to type another one"). The lead then asks the owner again. An unknown model on a found engine is saved with a warning, not refused, because some CLIs cannot list models.

### 4. Turn runner and the fallback question

`turn()` (`team.sh:121-165`) stops being agy-only. It runs the role's engine with the run template. A turn **fails** on a non-zero exit, on quota text with no post, or on a timeout.

When a turn fails, or the CLI is missing, `team.sh` does not switch on its own. It logs one line and exits with code 4:
`NEEDS_FALLBACK role=BUILDER engine=agy:gemini-4-hydrogen-high reason=quota|missing|error|timeout`.

The lead then asks the owner, with three kinds of choices:
- the other found engines and models;
- type one (it must be found, or the lead asks again);
- "lead does this turn" (a subagent if the lead has one, else the lead itself).

The lead reruns with `--use`. The choice is saved for that task in `<task>/.use_<ROLE>`, so the owner is not asked again on every turn. It is used only while the main engine is down. Once the cooldown ends, the main engine is tried first again. Nothing is written to `pc.config` or `team.config` unless the owner asks for it.

Other points:
- The cooldown file becomes `.agents/team/.down_<engine>_<model>` and works for every engine. The `.git/info/exclude` lines in `init` cover `.down_*` and `work/`.
- The log lines name the engine: `BUILDER turn on copilot:gpt-x (full)`.
- `discuss` and `resume` pass exit code 4 up, and print the `team.sh` command to continue from where they stopped.
- `init` stops printing agy and claude paths and prints `team.sh team` instead.

### 5. Lead-neutral `SKILL.md` and first run

- "LEAD = this Claude Code session" becomes "LEAD = you, the agent reading this".
- "AskUserQuestion" becomes "your question tool if you have one, else ask in chat". "via the Agent tool" becomes "run the turn yourself (a subagent if you have one, else do it yourself in that role)".
- A short **Team setup** section says: before the first task, run `team.sh team`. If it prints `NO_TEAM_SET` or `MISSING`, run `team.sh detect`. Then ask the owner, role by role (no fallback question), with three kinds of choices: the detected engine:model options, "type your own" (it must be found) and "use defaults" (if a default engine is missing on this PC, only that role is asked). It also says what to do on `NEEDS_FALLBACK` (section 4). Save the answers with `team.sh setup --pc ...`. To set a team for one project, the owner says so, or the lead runs `team.sh setup` without `--pc`.
- **The lead helps the owner choose (owner request).** In each setup question and each `NEEDS_FALLBACK` question, the lead puts its recommended engine:model first, marked "(Recommended)", with a one-line reason. It also gives a short note on the other options, such as "faster, cheaper" or "strongest reviewer here, but slower". The lead picks from what `detect` found, using these rules in `SKILL.md`:
  - BUILDER: a fast, low-cost model that writes code well. It runs the most turns.
  - REVIEWER: the strongest reasoning model found. It decides PASS or FAIL.
  - JUDGE: a **different model** than the REVIEWER, so one model's blind spots don't decide. It can be the same family; for example, Neon as reviewer and Carbon as judge is fine. A different family is a plus, not a must (owner correction).
  - Avoid the same model for BUILDER and REVIEWER.
  - Prefer `tested` engines over `untested` ones.
  - For a fallback, prefer a **different engine** from the one that failed, because quota limits are usually per engine or account.
  - If the lead doesn't know a model, it says so and does not guess its strength.
- The roles table shows defaults, not the only allowed models.
- README: install steps for Claude Code (`~/.claude/skills/agent-team`) and for agy. The builder confirms which agy folder loads user skills; `~/.gemini/config/skills` exists on this PC and is the likely one.

## Calls made after the builder check (Claude's calls; the owner can change them)

- **Old keys are read per file.** Each config file is turned into new keys when it loads: an old `BUILDER_MODEL=x` in the project file becomes the project's `BUILDER=agy:x`. So an old project keeps its own models and does not follow a new PC team. This keeps the first anti-goal. To make an old project follow the PC team, run `team.sh setup --use-pc`, which removes the role keys from the project file.
- **`init` no longer copies a full `team.config`.** It writes a file of comments only, so a new project follows the PC team. `setup` (without `--pc`) replaces the keys it is given in the project file and converts any old keys left in that file to the new form.
- **Cooldown for every engine,** including a `--use` replacement. A quota failure on any engine writes its `.down_<engine>_<model>` file.
- **Timeout for every engine.** agy keeps `--print-timeout`. The other engines run under `timeout` (Git Bash and Linux have it). If `timeout` is not there, the turn runs without one, and `detect` warns about it.
- **A project file from another PC** can name a CLI that is missing here. That gives `NEEDS_FALLBACK reason=missing`, and the owner is asked as above.

## Left to the builder

- The exact `engines.conf` line syntax, and how `{prompt}` gets passed (argument or stdin) per engine. Windows command-line length is fine for today's prompt size of about 8.5 KB.
- The right no-prompt flag for grok and codex, checked with `--help` plus one real tiny turn.
- How to parse each model list, and how `detect` prints it.
- Tests: a small bash test script with fake engine binaries (shell scripts on a temp PATH), covering old-config compatibility, PC then project load order, `NEEDS_FALLBACK` (exit 4) for each reason, `--use` and `.use_<ROLE>`, and the cooldown per engine.
