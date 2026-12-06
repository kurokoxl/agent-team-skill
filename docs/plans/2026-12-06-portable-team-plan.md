# Portable team setup — Implementation Plan

Read first: this plan + the design doc below. Do not scan the project. Do not read outside the files each task names.

> **For agentic workers:** Steps use checkbox (`- [ ]`) syntax. Tick each box in this file when the step is done. Do not commit. The orchestrator verifies and commits.

**Goal:** `team.sh` runs any agent CLI for any role. The team comes from a PC default plus an optional project override. A failed turn stops with `NEEDS_FALLBACK` so the lead can ask the owner.

**Architecture:** One data file, `engines.conf`, describes each CLI. Two small bash libraries, `lib/engines.sh` (find, list models, run one turn) and `lib/config.sh` (load and write the team), are sourced by `team.sh`. `team.sh` keeps the review loop and adds the commands `detect`, `setup`, `team` and `engine add`.

**Tech Stack:** bash (3.2+), coreutils, git, awk, sed and grep. No new dependencies.

**Spec:** `docs/plans/2026-12-06-portable-team-design.md` (approved 2026-12-06)

## Global Constraints

- Bash 3.2 compatible (macOS): no associative arrays, no `${x,,}`, no `mapfile`.
- The prompt never passes through `eval`, `bash -c` or an unquoted expansion. Engine commands are built as a bash array.
- No new tools beyond bash, coreutils (`timeout` optional), git, awk, sed and grep.
- Must run on Windows Git Bash, Linux and macOS.
- Old `.agents/team/team.config` files (`BUILDER_MODEL=…; BUILDER_FALLBACK=…`, `AGY_TIMEOUT`, `AGY_COOLDOWN_MIN`) keep their models with no edits.
- Exit codes: `0` ok, `1` error or `NO_POST`, `2` usage, `3` `LEAD_DECISION_NEEDED`, `4` `NEEDS_FALLBACK`.
- Defaults: `BUILDER=agy:gemini-4-hydrogen-high`, `REVIEWER=agy:gemini-4-neon-medium`, `JUDGE=agy:claude-sonnet-5-5-medium`, `TURN_TIMEOUT=45m`, `COOLDOWN_MIN=360`.
- PC team home: `${AGENT_TEAM_HOME:-$HOME/.agents/team}`. The files there are `pc.config` and `engines.local.conf`.
- Never write secrets into any file. Agents never push, deploy or run destructive commands.

## Review Focus

1. A prompt with quotes, `$`, backticks and newlines reaches the engine byte for byte (Task 1, `test_prompt_passthrough`).
2. A binary path with a space in it, such as `Program Files`, is found and run (Task 1, `test_bin_path_with_space`).
3. A model id containing `:` or `/` (`opencode/grok`, `x:y:z`) splits on the first `:` only (Task 2, `test_split_first_colon`).
4. A config file with CRLF line endings, edited on Windows, loads the same as LF (Task 2, `test_crlf_config`).
5. On a first run there is no `$AGENT_TEAM_HOME` and no project config: `team` prints `NO_TEAM_SET` and exits 0, with no crash (Task 2, `test_no_team_set`).

## File map

| File | Job |
|---|---|
| `engines.conf` (new) | Built-in engine lines |
| `lib/engines.sh` (new) | Engine lookup, model list, run one turn |
| `lib/config.sh` (new) | Team loading (default → PC → project → env), old-key conversion, writing |
| `team.sh` (modify) | Sources both libs. New commands. `turn()`, `review_rounds()`, `resume()` and `init()` change |
| `tests/run.sh` (new) | All tests. `bash tests/run.sh [name]` |
| `tests/fakebin/` (new) | Fake engines: `agy`, `claude`, `copilot` |
| `SKILL.md`, `README.md`, `templates/team.config` (modify) | Lead-neutral text, team setup, helping the owner choose |
| `AGENTS.md` (new) | Short code map and lessons for agents |

---

### Task 1: Engines file, engine library, `detect` and `engine add`

Executor: agy `gemini-4-hydrogen-high`.

**Files:**
- Create: `engines.conf`, `lib/engines.sh`, `tests/run.sh`, `tests/fakebin/agy`, `tests/fakebin/claude`, `tests/fakebin/copilot`
- Modify: `team.sh:12-35` (source the lib; remove `find_bin`, `AGY=` and `CLAUDE=`), plus `team.sh:255-264` (add `detect` and `engine add` to the `case`)

**Interfaces:**
- Produces:
  - `engines.conf` line format: `name|bins|run|models|status`.
    - `bins`: space-separated names or paths; `~` means `$HOME`; globs allowed.
    - `run`: argument tokens separated by spaces. The tokens `{model}`, `{prompt}` and `{timeout}` are replaced whole. The token `<stdin` means the prompt goes to stdin and the token is dropped.
    - `models`: `cmd:<args>` (run `<bin> <args>`), `list:<id> <id>…`, or `none`.
    - `status`: `tested` or `untested`.
    - Lines starting with `#` are comments.
  - `eng_line NAME`: prints the line for NAME. A line in `$AGENT_TEAM_HOME/engines.local.conf` wins over `engines.conf`. Returns 1 if the name is unknown.
  - `eng_names`: prints all engine names, one per line, built-in first, with no duplicates.
  - `eng_bin NAME`: prints the absolute path of the first match (`command -v` first, then the `bins` paths), or nothing. Returns 1 if not found.
  - `eng_models NAME`: prints `<id>` lines. For `cmd:`, it keeps only lines whose first field looks like a model id (`^[A-Za-z0-9][A-Za-z0-9._/:-]*$`) and has another field after it. It drops lines such as `Fetching available models...`. Returns 3 when the source is `none`.
  - `eng_run NAME MODEL PROMPT TIMEOUT`: runs one turn. It prints combined stdout and stderr and returns the engine's exit code. If the `run` template has no `{timeout}` and `timeout` exists, it wraps the command in `timeout "$TIMEOUT"`. Exit code 124 means it timed out.
  - `team.sh detect`: one line per engine: `<name> <FOUND path|MISSING> <tested|untested> models: <ids space-separated | known: ids | type your own>`. Add `WARN: no timeout command` if `timeout` is missing.
  - `team.sh engine add NAME "RUN" ["MODELS"]`: appends `NAME||RUN|MODELS|untested` to `engines.local.conf`, or replaces the line if it exists. `MODELS` defaults to `none`.
- Built-in `engines.conf` lines. Check each against `<cli> --help` on this PC and fix the flags if needed:
  - `agy|agy ~/AppData/Local/agy/bin/agy.exe ~/.local/bin/agy|--model {model} --dangerously-skip-permissions --add-dir . --print-timeout {timeout} -p {prompt}|cmd:models|tested`
  - `claude|claude ~/.claude/local/claude|-p --model {model} --dangerously-skip-permissions --add-dir . <stdin|list:haiku sonnet opus|tested`
  - `copilot|copilot|-p {prompt} --model {model} --allow-all --add-dir .|list:auto|untested`
  - `codex|codex|exec -m {model} -C . --dangerously-bypass-approvals-and-sandbox - <stdin|none|untested`
  - `grok|grok ~/.grok/bin/grok|-p {prompt} -m {model}|cmd:models|untested` (add grok's no-permission-prompt flag from `grok --help`)
  - `gemini|gemini|-m {model} --yolo -p {prompt}|none|untested`
  - `opencode|opencode|run -m {model} {prompt}|cmd:models|untested`
  - `cursor-agent|cursor-agent|-p --force -m {model} {prompt}|none|untested`

- [x] **Step 1: Write the fake engines.** `tests/fakebin/{agy,claude,copilot}` are bash scripts.
  - They read the prompt from the args, or from stdin when no `-p` value is given.
  - They write it to `$FAKE_LOG/<name>.prompt` and the args to `$FAKE_LOG/<name>.args`.
  - They behave by `$FAKE_MODE_<NAME>` (upper case): `ok` finds `Post in <path>/THREAD.md` in the prompt and appends `### [9] FAKE` to that file, then exits 0. `quota` prints `429 quota exceeded` and exits 1. `error` exits 1. `nopost` exits 0 and writes nothing. `sleep` runs `sleep 5`.
  - `agy models` prints `Fetching available models...`, then `m-one\tModel One`, then `m-two\tModel Two`.
- [x] **Step 2: Write `tests/run.sh`.** It has tiny `assert_eq` and `assert_contains` helpers, and runs every `test_*` function or the one named in `$1`. Each test runs in a temp git repo. It sets `HOME` and `AGENT_TEAM_HOME` to temp dirs, puts `PATH="<abs>/tests/fakebin:<dir of git>:/usr/bin:/bin"` (git lives in `/mingw64/bin` on Git Bash; real agy, copilot and codex must not be on this PATH), and sets `FAKE_LOG` to a temp dir. It prints `PASS n/n` or the failing names, and exits non-zero on failure. Tests for this task:
  - `test_detect_found_and_missing`: `detect` shows `agy FOUND`, `codex MISSING`, and agy's models exactly `m-one m-two`.
  - `test_detect_known_list`: `claude` shows `known: haiku sonnet opus`.
  - `test_local_engine_overrides`: after `engine add agy "x {prompt}"`, `eng_line agy` prints the local line.
  - `test_engine_add_new`: `engine add mycli "-m {model} {prompt}"` shows up in `detect` as `untested` with `type your own`.
  - `test_prompt_passthrough`: `eng_run agy m 'a "b" $HOME `x` <newline> c' 1m`. `$FAKE_LOG/agy.prompt` equals the input byte for byte. Same check for `claude` (stdin).
  - `test_bin_path_with_space`: a fake in `"$HOME/my bin/copilot"` with that dir listed in a local `copilot` line's `bins` is found and runs.
  - `test_timeout_wrap`: with `FAKE_MODE_COPILOT=sleep`, `eng_run copilot m p 1s` returns 124.
- [x] **Step 3: Run `bash tests/run.sh` and check that the new tests fail.**
- [x] **Step 4: Implement `engines.conf`, `lib/engines.sh` and the two `team.sh` commands** to the interfaces above. Build the run command as an array token by token.
- [x] **Step 5: Run `bash tests/run.sh`.** Expected: `PASS 7/7`.
- [x] **Step 6: Check the run templates on this PC.** Run `bash team.sh detect` from the repo. Then run `agy --help`, `copilot --help`, `codex exec --help` and `grok --help`, fix any flag in `engines.conf` that doesn't match, and report every change. Do not run real model turns in this task.

---

### Task 2: Team config, `setup`, `team` and `init`

Executor: agy `claude-sonnet-5-5-medium` (migration logic).

**Files:**
- Create: `lib/config.sh`
- Modify:
  - `team.sh:17-23`: remove the default and `source` lines; call `cfg_load`.
  - `team.sh:35`: `get` reads the new keys.
  - `team.sh:238-253`: `init`.
  - `team.sh:255-264`: add `setup` and `team` to the `case`.
  - `templates/team.config`: becomes comments only.
- Test: `tests/run.sh`

**Interfaces:**
- Consumes: `eng_line`, `eng_bin` and `eng_names` from Task 1.
- Produces:
  - `split_em "engine:model"`: sets `EM_ENGINE` and `EM_MODEL`, splitting on the first `:`.
  - `cfg_load`: sets `BUILDER`, `REVIEWER`, `JUDGE`, `TURN_TIMEOUT` and `COOLDOWN_MIN`, plus `SRC_BUILDER`, `SRC_REVIEWER` and `SRC_JUDGE` (`default|pc|project|env`).
    - Layer order: defaults, then `$AGENT_TEAM_HOME/pc.config`, then `$REPO/.agents/team/team.config`, then the environment values captured when the script starts.
    - Each file is read in a clean scope, with `\r` stripped. Inside each file, `<ROLE>_MODEL=x` with no `<ROLE>=` becomes `<ROLE>=agy:x`. `*_FALLBACK` is ignored. `AGY_TIMEOUT` and `AGY_COOLDOWN_MIN` are aliases for `TURN_TIMEOUT` and `COOLDOWN_MIN`.
    - The file is sourced only after the `\r` strip, into a subshell that prints `KEY=VALUE` lines back. Only `BUILDER`, `REVIEWER`, `JUDGE`, `*_MODEL`, `TURN_TIMEOUT`, `COOLDOWN_MIN`, `AGY_TIMEOUT` and `AGY_COOLDOWN_MIN` are read.
  - `cfg_has_team`: returns 0 if `pc.config` or the project `team.config` sets any role (new or old key).
  - `cfg_write FILE KEY=VAL…`: replaces or adds each key. It turns old `<ROLE>_MODEL=x` lines in that file into `<ROLE>=agy:x` (unless `<ROLE>=` is being written), and drops `*_FALLBACK` keys. It keeps comments and other keys. It writes LF and creates the parent dir.
  - `team.sh setup [--pc] [--defaults | --use-pc | ROLE=engine:model …]`:
    - `--pc` writes `pc.config`; otherwise it writes the project `team.config`.
    - Every engine must be known and found. Otherwise it prints `SETUP_REFUSED engine=<e> (not found on this PC) — pick another` and exits 2 without writing anything.
    - An unknown model on a found engine is written with `WARN: model <m> not in <e> list`.
    - `--defaults` writes the default role keys. A role whose default engine is missing is skipped with `ASK role=<ROLE> (default engine <e> missing)`.
    - `--use-pc` removes the role keys (new and old) from the project file.
  - `team.sh team`: prints `NO_TEAM_SET` when `cfg_has_team` fails. Then for each role: `<ROLE> <engine:model> from=<src> <ok|MISSING>`.
  - `init`: copies the comments-only template if no `team.config` exists, adds `work/` and `.agents/team/.down_*` to `.git/info/exclude`, and prints the output of `team`.

- [x] **Step 1: Add the failing tests:**
  - `test_defaults_only`: no configs. `team` prints `NO_TEAM_SET` and `BUILDER agy:gemini-4-hydrogen-high from=default`.
  - `test_no_team_set`: `AGENT_TEAM_HOME` doesn't exist. `team` exits 0 and prints `NO_TEAM_SET`.
  - `test_old_project_config`: the project file is today's `templates/team.config` content. `BUILDER agy:gemini-4-hydrogen-high from=project`. The old `BUILDER_FALLBACK=haiku` has no effect.
  - `test_old_project_beats_new_pc`: `pc.config` sets `BUILDER=copilot:auto` and the project has the old `BUILDER_MODEL=x`. Result: `BUILDER agy:x from=project`.
  - `test_pc_then_project`: the PC sets all three roles and the project sets only `JUDGE=claude:opus`. Then `JUDGE from=project`, and the others are `from=pc`.
  - `test_env_wins`: `BUILDER=claude:haiku bash team.sh team` gives `from=env`.
  - `test_split_first_colon`: `split_em "opencode:opencode/grok"` gives `opencode` and `opencode/grok`. `split_em "x:y:z"` gives `x` and `y:z`.
  - `test_crlf_config`: a CRLF project file loads the same as LF.
  - `test_setup_refuses_missing`: `setup --pc BUILDER=codex:m` exits 2, prints `SETUP_REFUSED`, and leaves no `pc.config`.
  - `test_setup_writes_and_converts`: the project has old keys. `setup REVIEWER=copilot:auto` leaves the file with `BUILDER=agy:gemini-4-hydrogen-high`, `REVIEWER=copilot:auto`, no `*_MODEL` keys and no `*_FALLBACK` keys.
  - `test_setup_defaults_missing_engine`: with the agy fake removed from PATH, `setup --pc --defaults` prints `ASK role=BUILDER` for all three roles.
  - `test_use_pc`: `setup --use-pc` removes the role keys from the project file, so `team` shows `from=pc`.
- [x] **Step 2: Run `bash tests/run.sh` and check that the new tests fail.**
- [x] **Step 3: Implement `lib/config.sh` and the `team.sh` changes** to the interfaces above.
- [x] **Step 4: Run `bash tests/run.sh`.** Expected: all pass (Task 1 + Task 2 = `PASS 19/19`).

---

### Task 3: Turn runner, `NEEDS_FALLBACK`, `--use` and the resume stage

Executor: agy `claude-sonnet-5-5-medium`.

**Files:**
- Modify:
  - `team.sh:121-165`: `turn()`.
  - `team.sh:178-216`: `review_rounds()`, `discuss()` and `resume()`.
  - `team.sh:255-264`: argument parsing for `--use`.
- Test: `tests/run.sh`

**Interfaces:**
- Consumes: `eng_bin`, `eng_run`, `split_em`, `cfg_load`, and the role vars.
- Produces:
  - **CLI:** `team.sh turn <task> <ROLE> "<instr>" [full|lite] [--use engine:model]`. Also `team.sh discuss|resume <task> [rounds] [--use ROLE=engine:model]…`.
  - **Down marks:** `down_file E M` gives `.agents/team/.down_<E>_<M>`, with `/` and `:` in M replaced by `_`. `is_down E M` is true if that file is newer than `COOLDOWN_MIN` minutes.
  - **`.use_<ROLE>` file:** `<task>/.use_<ROLE>` holds one line, `<engine:model> <reason>`. It is written whenever `--use` is given for a role.
  - **`turn` order:**
    1. If `--use` was given on this call, run that engine only.
    2. Otherwise, try the primary: skip it if its binary is missing (reason `missing`) or `is_down` (reason `quota`). Run it if usable. Success ends the turn.
    3. On primary failure or skip, try `.use_<ROLE>` if it exists, its engine is found and it is not down. The primary is tried first again on later turns only when the `.use` reason is `quota`. For `missing|error|timeout`, `.use` is used first for the rest of the task.
    4. If everything failed, log `NEEDS_FALLBACK role=<ROLE> engine=<e:m> reason=<quota|missing|error|timeout>` and return 4.
  - **Failure reasons:** rc 124 is `timeout`. Non-zero rc with `QUOTA_RE` in the last 20 lines, or rc 0 with quota text and no post, is `quota`, and `touch`es the down file. Any other non-zero rc is `error`. Rc 0 with no new THREAD post logs `NO_POST role=<ROLE>` and returns 1, with no fallback.
  - **Log lines:** `[HH:MM:SS] <ROLE> turn on <e:m> (<mode>)` and `[HH:MM:SS] <ROLE> <e:m> skipped (<reason>)`.
  - **Stage file:** before each turn, `review_rounds` writes `<task>/.stage` as `<ROLE> <round>`. If a turn returns 4, it prints `continue: team.sh resume <task> <rounds> --use <ROLE>=<engine:model>` and returns 4.
    - `resume` reads `.stage` if present and starts at that role and round. Otherwise it keeps today's behaviour: BUILDER fix, then round `.review_round`+1.
    - `.stage` is removed on PASS, on max rounds, or on exit 3 (where today's `.review_round` is written).
  - `FALLBACK_NEEDS_LEAD` and every agy-only or claude-only branch are removed.

- [x] **Step 1: Add the failing tests**, using the fakes and `FAKE_MODE_*`:
  - `test_turn_ok`: with `BUILDER=agy:m`, the post is added, rc is 0, and the log has `BUILDER turn on agy:m (full)`.
  - `test_turn_quota_marks_down`: `FAKE_MODE_AGY=quota` gives rc 4, the log has `NEEDS_FALLBACK role=BUILDER engine=agy:m reason=quota`, and `.agents/team/.down_agy_m` exists.
  - `test_turn_missing`: with `BUILDER=codex:x`, rc is 4 and the reason is `missing`.
  - `test_turn_error` and `test_turn_timeout` (`TURN_TIMEOUT=1s`, `FAKE_MODE_COPILOT=sleep`, `BUILDER=copilot:m`): the reasons are `error` and `timeout`.
  - `test_turn_nopost`: rc is 1 with `NO_POST role=BUILDER` and no `NEEDS_FALLBACK`.
  - `test_use_flag`: after a quota failure, `turn … --use claude:haiku` runs claude, writes `.use_BUILDER` = `claude:haiku quota`, and returns 0.
  - `test_use_file_while_down`: on the next `turn` with no flag, agy is skipped (`skipped (quota)`) and claude runs, with no `NEEDS_FALLBACK`.
  - `test_use_file_after_cooldown`: with `COOLDOWN_MIN=0`, the next turn tries agy first.
  - `test_use_file_error_sticks`: when `.use_BUILDER` has reason `error`, the next turn runs claude first and never calls agy (no `agy.args` written).
  - `test_use_fails_too`: if both fail, rc is 4 and the engine in the message is the `.use` engine.
  - `test_discuss_stops_and_resumes`: `REVIEWER` quota in round 1 gives `discuss` rc 4, `.stage` = `REVIEWER 1`, and the `continue:` line. Then `resume … --use REVIEWER=claude:sonnet` with `FAKE_MODE_CLAUDE=ok` starts at REVIEWER round 1. Check `claude.prompt` has `Review round 1`.
  - `test_resume_without_stage`: the old behaviour still holds. `.review_round` = 1 and no `.stage` means it starts with the BUILDER fix.
- [x] **Step 2: Run `bash tests/run.sh` and check that the new tests fail.**
- [x] **Step 3: Implement the changes** to the interfaces above.
- [x] **Step 4: Run `bash tests/run.sh`.** Expected: all pass (`PASS 32/32`).

---

### Task 4: Lead-neutral docs, team setup section and real smoke test

Executor: agy `gemini-4-hydrogen-high`.

**Files:**
- Modify:
  - `SKILL.md`: whole file. Keep the rules and flow sections; change the role, setup and lead wording.
  - `README.md`: the Roles, Install and Commands sections.
  - The header comment in `team.sh:2-10`.
- Create: `AGENTS.md`

**Interfaces:**
- Consumes: every command and message named in Tasks 1-3, with exact spellings.

- [x] **Step 1: Update `SKILL.md`** per design section 5. The mandatory content:
  - "LEAD = you, the agent reading this (Claude Code, agy, or any agent)".
  - No `AskUserQuestion` and no "Agent tool". Use "your question tool if you have one, else ask in chat", and "a subagent if you have one, else do it yourself in that role".
  - **Team setup** section: run `team.sh team`. On `NO_TEAM_SET` or `MISSING`, run `team.sh detect`, then ask the owner role by role. Offer the found engine:model options, "type your own" (it must be found; on `SETUP_REFUSED`, ask again) and "use defaults" (`setup --pc --defaults`; ask only the roles it prints `ASK` for). Save with `setup --pc`. A per-project team uses `setup` without `--pc`.
  - **Helping the owner choose:** the recommended option comes first, marked "(Recommended)", with a one-line reason and a short note on the others. The rules are copied from the design: BUILDER is fast and low cost; REVIEWER is the strongest reasoning model found; JUDGE is a different model than the REVIEWER, possibly from the same family (for example Neon reviewer and Carbon judge), with a different family as a plus, not a must; avoid the same model for BUILDER and REVIEWER; prefer `tested` engines; for a fallback, prefer a different engine than the one that failed; say "I don't know this model" rather than guess.
  - **On `NEEDS_FALLBACK` (exit 4):** ask the owner with the choices other found engines, type one, or "lead does this turn". Rerun with `--use`, or with the printed `continue:` command. Do not save to config unless the owner asks.
  - The roles table shows the defaults as defaults. Remove the agy and claude fallback paragraph (`SKILL.md:18`).
- [x] **Step 2: Update `README.md`.**
  - Roles become "defaults, change with `team.sh setup`", with no fallback column.
  - Commands get `detect`, `setup`, `team`, `engine add` and `--use`.
  - Install gets the Claude Code path, plus agy: confirm the agy user-skills folder by checking `~/.gemini/config/skills` and `agy --help`. Write the one you confirm, or "copy into your agent's skills folder" if you can't confirm it.
- [x] **Step 3: Write `AGENTS.md`** (≤ 40 lines): the file map table from this plan, the test command `bash tests/run.sh`, the exit codes, and an empty `## Patterns and lessons`.
- [x] **Step 4: Real smoke test on this PC.** In a temp git repo (`mktemp -d`, `git init`), run:
  - `bash <repo>/team.sh init`;
  - `bash <repo>/team.sh detect`;
  - for each FOUND engine among agy, copilot, codex and grok: `bash <repo>/team.sh new work/smoke_<e> smoke`, then `bash <repo>/team.sh turn work/smoke_<e> BUILDER "Append one post saying hello. Change no files." lite --use <e>:<a cheap model from detect, or auto>`.

  Report the rc and the `discuss.log` tail for each. For an engine whose turn posts and returns 0, set `status` to `tested` in `engines.conf`. For one that fails, fix its `run` template and retry once, then report.
- [x] **Step 5: Run `bash tests/run.sh`.** Expected: `PASS 32/32`. Then add at most 5 lessons to `AGENTS.md`.

---

## Verification by the orchestrator (after each task)

- Read the diff. Run `bash tests/run.sh` myself. Check that the ticked boxes match real files.
- After Task 4: run `team.sh team` and `team.sh detect` from a real project. Check that `SKILL.md` has no `AskUserQuestion`, `Agent tool` or `FALLBACK_NEEDS_LEAD` left (`grep`).
