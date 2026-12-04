# agent-team skill

Install (all projects): unzip so the folder is `~/.claude/skills/agent-team/` (Windows: `%USERPROFILE%\.claude\skills\agent-team\`).
Needs: Git Bash (Windows) or bash, `agy` (Antigravity CLI) and/or Claude Code CLI logged in.
In each project: `bash ~/.claude/skills/agent-team/team.sh init`, then fill `.agents/team/knowledge/project.md`.
Commands:
- `team.sh init` — initialise `.agents/team/` (with `INDEX.md`, `project.md`, memory files, `team.config`) and `.git/info/exclude`.
- `team.sh new <task_dir> ["<topic>"]` — scaffold `PROGRESS.md`, `THREAD.md`, `HANDOFF.md`, and `CONTEXT.md`.
- `team.sh turn <task_dir> <ROLE> "<instr>" [full|lite]` — run one turn (`lite` skips `INDEX.md` inlining and planning docs).
- `team.sh discuss <task_dir> [rounds]` — delta-aware review loop (`VERDICT: PASS` stops; skips redundant defend/judge/fix turns).
- `team.sh prompt <task_dir> <ROLE> "<instr>" [full|lite]` — print the exact prompt (with inlined context & knowledge freshness) for LEAD fallback.
- `team.sh status <task_dir>` — print tail of `PROGRESS.md`, `HANDOFF.md`, and the latest `THREAD.md` post.

Templates (`templates/`): `INDEX.md`, `project.md`, `topic.md`, `memory.md`, `handoff.md`, `context.md`, `team.config`.
Quota cooldown: when `agy` fails with a quota/rate-limit error, `team.sh` creates `.agents/team/.agy_down_<model>` (`AGY_COOLDOWN_MIN=360`) and routes straight to fallback (`rm` the file to retry early).
Use: in Claude Code type `/agent-team <what you want built>`. See `SKILL.md`.
