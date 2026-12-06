# agent-team-skill

Bash driver and skill for running a portable multi-model agent team across any git project.

## File map

| File | Job |
|---|---|
| `engines.conf` | Built-in engine lines (`name|bins|run|models|status`) |
| `lib/engines.sh` | Engine lookup, model list, run one turn |
| `lib/config.sh` | Team loading (default -> PC -> project -> env), old-key conversion, writing |
| `team.sh` | Main CLI driver; sources both libs and runs turns and review loops |
| `tests/run.sh` | Test suite: `bash tests/run.sh [name]` |
| `tests/fakebin/` | Fake engines (`agy`, `claude`, `copilot`) for tests |
| `SKILL.md` | Agent instructions, setup flow, and role rules |
| `README.md` | User install, setup, and command guide |
| `templates/team.config` | Comment-only template for per-project overrides |
| `AGENTS.md` | Short code map and lessons for agents |

## Tests and exit codes

- Run tests: `bash tests/run.sh` (or `bash tests/run.sh <test_name>`).
- Exit codes: `0` ok, `1` error or `NO_POST`, `2` usage, `3` `LEAD_DECISION_NEEDED`, `4` `NEEDS_FALLBACK`.

## Patterns and lessons

- `grok models` prints a bullet list (`  * id (default)`, `  - id`); `eng_models` parses bullets.
- Windows has an unrelated `timeout.exe`; only GNU `timeout` (`timeout --version` works) is used.
- `agy` Claude models have a separate `third-party` quota; Gemini models keep working when it is hit.
- `agy` user skills on Windows live in `~/.gemini/config/skills/` (verified with `agy --help` and existing skills).
- `copilot` (`auto`) runs non-interactively with `-p {prompt} --model {model} --allow-all --add-dir .` on Git Bash.

