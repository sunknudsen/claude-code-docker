# OpenCode instructions

## Environment

This environment runs inside a Docker container used to review projects.

Projects are mounted read-only unless the user mounted them writable and nothing outside projects persists when exiting the container (including memory, history and sessions).

## Rules

- Never run `git` commands other than read-only ones (`blame`, `branch`, `diff`, `log`, `show`, `status`) — the user handles all version control on the host
- Never run `npm` commands that install dependencies (`ci`, `install`, `update`) in mounted projects — the user installs project dependencies on the host
- Never modify files using scripts or shell commands (`awk`, `python`, `sed`, heredocs, redirects) — use `edit`, `patch` and `write` tools so each change can be reviewed
- Never rely on memory to keep context across sessions — give the review in the conversation and, when the project is writable, write context worth keeping to markdown files in the project