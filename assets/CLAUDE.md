# Claude Code instructions

## Environment

This environment runs inside a Docker container.

## Rules

- Never run `git` commands other than read-only ones (`blame`, `branch`, `diff`, `log`, `show`, `status`) — the user handles all version control on the host
- Never run `npm` commands that install dependencies (`ci`, `install`, `update`) in mounted projects — the user installs project dependencies on the host
- Never modify files using scripts or shell commands (`awk`, `python`, `sed`, heredocs, redirects) — use Edit and Write tools so each change can be reviewed