# Claude Code instructions

## Environment

This environment runs inside a Docker container. Claude edits files only — the user runs all `npm` and `node` commands on the host machine.

## Rules

- Never run `git` write commands (`add`, `commit`, `fetch`, `merge`, `pull`, `push`, `rebase`, `reset`, `restore`, `rm`, `stash`) — the user handles all version control on the host
- Read-only `git` commands (`blame`, `branch`, `diff`, `log`, `show`, `status`) are allowed
- Never run `node` or `npm` commands — the user runs these on the host
- Never run `perl` or `python3` commands
