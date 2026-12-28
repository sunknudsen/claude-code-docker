# claude-code-docker

## Run Claude Code on Apple silicon

claude-code-docker runs [Claude Code](https://code.claude.com/docs/en/overview) in hardened [Docker](https://docs.docker.com/) container on Apple silicon Mac.

Containers are isolated from macOS host (only explicitly mounted directories are shared) and run as non-root user with all capabilities dropped. Claude Code data is persisted using `claude-data` volume.

See [security model](docs/security-model.md) for boundaries, safeguards and known residual risks.

If you wish to support project, please star [repo](https://github.com/sunknudsen/claude-code-docker) and consider a [donation](https://sunknudsen.com/donate).

## Setup

### Step 1: clone repo

> Heads-up: running `git` will trigger “Command Line Tools” install unless already installed.

> Heads-up: replace `v2.1.0` with desired [release](https://github.com/sunknudsen/claude-code-docker/releases) tag.

```console
$ git clone https://github.com/sunknudsen/claude-code-docker.git

$ cd claude-code-docker

$ git checkout v2.1.0
```

### Step 2: install [Homebrew](https://brew.sh/)

```console
$ /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/master/install.sh)"

$ echo 'export PATH=$PATH:/opt/homebrew/bin' >> ~/.zshrc && source ~/.zshrc
```

### Step 3: disable Homebrew analytics

```console
$ brew analytics off
```

### Step 4: install dependencies

```console
$ brew install colima docker docker-buildx
```

### Step 5: configure [Docker](https://docs.docker.com/)

```console
$ mkdir -p $HOME/.docker

$ cp config.json.sample $HOME/.docker/config.json
```

### Step 6: configure .env

> Heads-up: setting `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` or `DISABLE_TELEMETRY=1` [environment variables](https://code.claude.com/docs/en/env-vars) may break Remote Control, see [troubleshooting](https://code.claude.com/docs/en/remote-control#%E2%80%9Dremote-control-is-not-yet-enabled-for-your-account%E2%80%9D).

```console
$ cp .env.sample .env
```

### Step 7: configure [Colima](https://github.com/abiosoft/colima)

`colima.yaml.sample` caps build cache at 5GB (Docker otherwise keeps build cache of every image build, including ephemeral session images, until pruned), disables communication between containers, provisions firewall rules and installs security updates in background when virtual machine starts (and daily while it is running).

Firewall rules are enforced by virtual machine (container cannot alter them) and drop container traffic to host and local network (DNS excepted) and all IPv6 traffic, to keep container from reaching services listening on host or local network (Internet access is not restricted and safeguard has limits, see [security model](docs/security-model.md)).

`--mount none` disables Colima default which mounts home directory as writable (requires Colima 0.10.0 or later), given bind mounts are configured by `utilities/run.sh`, and `--save-config=false` keeps Colima from saving options to `colima.yaml` (which would otherwise list bind mounts of last session).

> Heads-up: `utilities/run.sh` refuses to run Claude Code unless firewall rules are enforced by virtual machine, communication between containers is disabled by Docker and bind mounts are disabled in `colima.yaml` (`mounts: null`).

```console
$ mkdir -p $HOME/.colima/claude-code

$ cp colima.yaml.sample $HOME/.colima/claude-code/colima.yaml

$ colima --profile claude-code start \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount none \
  --save-config=false
```

### Step 8: update Docker

Colima virtual machine image ships with Docker and containerd that may be months old (see [upgrade](#upgrade) step 5).

Security updates are installed in background when virtual machine starts, during which package manager is locked, so first command waits until they are installed (which may take a few minutes).

```console
$ colima --profile claude-code ssh -- sh -c "while systemctl is-active --quiet security-upgrades; do sleep 5; done"

$ colima --profile claude-code update
```

### Step 9: install AppArmor profile

Profile is Docker default profile extended using rules that prevent container from creating or changing anything named `.git` or `node_modules` in bind mounts (see [security model](docs/security-model.md)) and is loaded by virtual machine on every start.

> Heads-up: requires Colima to be running (see [setup](#setup) step 7).

> Heads-up: `utilities/run.sh` refuses to run Claude Code unless profile is installed and loaded by virtual machine.

```console
$ colima --profile claude-code ssh -- sudo mkdir -p /etc/claude-code-docker

$ colima --profile claude-code ssh -- sudo tee /etc/claude-code-docker/docker-default < apparmor/docker-default > /dev/null

$ colima --profile claude-code ssh -- sudo tee /etc/apparmor.d/claude-code < apparmor/claude-code > /dev/null

$ colima --profile claude-code ssh -- sudo apparmor_parser --replace /etc/apparmor.d/claude-code
```

### Step 10: build claude-code image

Claude Code auto-updates are disabled (`DISABLE_AUTOUPDATER` in `Dockerfile`) since container is ephemeral, rebuild image to upgrade Claude Code (see [upgrade](#upgrade)).

Managed settings (`assets/managed-settings.json`, copied to `/etc/claude-code` and not writable by container user) set `allowManagedHooksOnly` so hooks found in user or project settings (which could approve tool calls without asking) do not run and `allowManagedPermissionRulesOnly` so permission rules saved using “Yes, and don’t ask again” (written to `.claude/settings.local.json` in project) are ignored and Claude Code always asks. Sessions start in mode that asks (`permissions.defaultMode`) and auto and bypass permissions modes are disabled.

When image includes [Node.js](https://nodejs.org/en), npm prefix is set to `~/.local` so `npm install --global` works as non-root user (globally installed packages do not persist when exiting container) and npm is configured to ignore lifecycle scripts (`NPM_CONFIG_IGNORE_SCRIPTS=true`) so `npm install` behaves like `npm install --ignore-scripts` (use `npm install --ignore-scripts=false` to run scripts when required).

> Heads-up: use `--target claude-node` to include Node.js and `--build-arg node_version=<version>` to override default Node.js version.

```console
$ export DOCKER_HOST=unix://$HOME/.colima/claude-code/docker.sock

$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  .
```

### Step 11: stop Colima

Bind mounts cannot be added while Colima is running, so Colima is stopped and `utilities/run.sh` starts it with bind mounts when needed.

```console
$ colima --profile claude-code stop
```

## Usage

**Use <kbd>Ctrl+D</kbd> to exit container and stop Colima (unless another instance is running).**

### Run Claude Code

Project is shared with container using bind mount and following safeguards apply (see [security model](docs/security-model.md)):

- **Secrets**: to prevent leaking secrets to Claude, mounting directories that contain `.env` files (`.env.sample` and `.env.example` are allowed), home directory (or one of its parents) and `$HOME/.envs` (or one of its subdirectories) is refused
- **Git**: to prevent container from planting git config or hooks that run commands on host, nothing named `.git` can be created or changed in bind mounts, so `git` write commands, `git clone` and `git init` fail in bind mounts and changes must be committed on host
- **Node.js dependencies**: dependencies are expected to be installed on host, not in container, so nothing named `node_modules` can be created or changed in bind mounts, given changes to dependencies do not show in `git diff` or `git status` and run on host when project is used there (other files and directories ignored by git are not protected)
- **Bind mounts**: bind mounts whose name starts with dot, whose `.git` or `node_modules` is symlink or which are located in `.git` or `node_modules` are refused (safeguards do not apply to them), as are paths that are symlinks or are reached through symlinks (`utilities/run.sh` shows path to use instead)
- **Network**: to prevent container from reaching services listening on host or local network, `utilities/run.sh` refuses to run unless firewall rules are enforced by virtual machine (see [setup](#setup) step 7)

> Heads-up: replace `$HOME/Code/project` with absolute path to project (more than one path can be specified, append `:ro` to mount path read-only, defaults to `:rw`).

> Heads-up: use `--publish <port>[:<port>]` to publish container port to host (bound to `127.0.0.1`).

> Heads-up: use `--reviewer <name>` to run Claude Code, Codex or OpenCode as reviewer (see [review using Claude Code, Codex or OpenCode](#review-using-claude-code-codex-or-opencode)).

> Heads-up: use `--allow-env <path|pattern>` to bypass safeguard for .env files matching absolute path (file or directory) or glob pattern (for example `--allow-env "$HOME/Code/project/.env.*"`, patterns must be quoted and can be specified multiple times and `--allow-env "*"` bypasses safeguard entirely).

> Heads-up: container has unrestricted outbound Internet access, consider using application-layer firewall such as [Little Snitch](https://www.obdev.at/products/littlesnitch/) to monitor outbound connections made by Colima.

> Heads-up: container can read and write clipboard of host using terminal emulator, in iTerm2 (Settings → General → Selection), set “Allow sending of clipboard contents?” to “Never” and, for sensitive use cases, uncheck “Applications in terminal may access clipboard” (see [security model](docs/security-model.md)).

```console
$ utilities/run.sh $HOME/Code/project
```

### Run Claude Code with session packages

Session packages are installed in ephemeral session image which is automatically removed when exiting container.

> Heads-up: replace `gnupg` with desired package (more than one package can be specified) and `$HOME/Code/project` with absolute path to project.

```console
$ utilities/run.sh --package gnupg $HOME/Code/project
```

### Run Claude Code without bind mounts

No host directories are shared and files created in container do not persist when exiting container (Claude Code data is persisted using `claude-data` volume).

```console
$ utilities/run.sh
```

## Upgrade

Run from time to time (not only when new release is published) to keep dependencies, Claude Code, Docker and reviewers (if applicable) up to date.

### Step 1: stop Colima

> Heads-up: exit running instances first.

```console
$ colima --profile claude-code stop
```

### Step 2: upgrade dependencies

```console
$ brew upgrade colima docker docker-buildx lima
```

### Step 3: upgrade repo

> Heads-up: replace `v2.1.0` with desired [release](https://github.com/sunknudsen/claude-code-docker/releases) tag (use `utilities/run.sh --version` to show current version).

```console
$ git fetch

$ git checkout v2.1.0
```

### Step 4: update Colima config

`colima.yaml.sample` may have changed since Colima was configured (see [setup](#setup) step 7).

```console
$ cp colima.yaml.sample $HOME/.colima/claude-code/colima.yaml

$ colima --profile claude-code start \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount none \
  --save-config=false
```

### Step 5: update Docker

Updates Docker and containerd running in virtual machine.

Security updates of virtual machine (including kernel) are installed in background when virtual machine starts and daily while it is running (upgraded kernel is used on next start), which does not cover Docker and containerd.

Package manager is locked while security updates are being installed, so first command waits until they are installed (which may take a few minutes).

> Heads-up: when updated Docker ships different default AppArmor profile, `utilities/run.sh` refuses to run until claude-code-docker is upgraded to release that includes that profile (see [security model](docs/security-model.md)).

```console
$ colima --profile claude-code ssh -- sh -c "while systemctl is-active --quiet security-upgrades; do sleep 5; done"

$ colima --profile claude-code update
```

### Step 6: update AppArmor profile

See [setup](#setup) step 9.

```console
$ colima --profile claude-code ssh -- sudo mkdir -p /etc/claude-code-docker

$ colima --profile claude-code ssh -- sudo tee /etc/claude-code-docker/docker-default < apparmor/docker-default > /dev/null

$ colima --profile claude-code ssh -- sudo tee /etc/apparmor.d/claude-code < apparmor/claude-code > /dev/null

$ colima --profile claude-code ssh -- sudo apparmor_parser --replace /etc/apparmor.d/claude-code
```

### Step 7: rebuild claude-code image

Rebuilding image automatically upgrades Claude Code.

> Heads-up: use `--target claude-node` if image was built with Node.js (see [setup](#setup) step 10).

```console
$ export DOCKER_HOST=unix://$HOME/.colima/claude-code/docker.sock

$ docker build \
  --file Dockerfile \
  --no-cache \
  --tag claude-code:latest \
  .
```

### Step 8: rebuild reviewer images (if applicable)

Rebuilding images automatically upgrades Claude Code, Codex and OpenCode (see [review using Claude Code, Codex or OpenCode](#review-using-claude-code-codex-or-opencode)).

```console
$ export DOCKER_HOST=unix://$HOME/.colima/claude-code/docker.sock

$ docker build \
  --file reviewers/claude/Dockerfile \
  --no-cache \
  --tag claude-code-reviewer-claude:latest \
  .

$ docker build \
  --file reviewers/codex/Dockerfile \
  --no-cache \
  --tag claude-code-reviewer-codex:latest \
  .

$ docker build \
  --file reviewers/opencode/Dockerfile \
  --no-cache \
  --tag claude-code-reviewer-opencode:latest \
  .
```

### Step 9: reclaim disk space

Removes dangling images (previous claude-code images left behind by rebuilds) and build cache (recreated on demand by session image builds and claude-code image rebuilds), then releases freed space to macOS (Colima disk is sparse file, so space is only released once freed blocks are trimmed).

Can also be run on its own (Colima is started and stopped) or from another terminal while Claude Code is running (Colima is left running).

> Heads-up: `claude-data` volume is never touched — it holds Claude Code data and is detached (hence “unused” to Docker) whenever no container is running, so never run `docker volume prune` or `docker system prune --volumes` on claude-code profile.

```console
$ utilities/prune.sh
```

### Step 10: stop Colima

Bind mounts cannot be added while Colima is running, so Colima is stopped and `utilities/run.sh` starts it with bind mounts when needed.

```console
$ colima --profile claude-code stop
```

## Extras

### Review using Claude Code, Codex or OpenCode

Runs Claude Code, [Codex](https://developers.openai.com/codex/cli) or [OpenCode](https://opencode.ai/docs/) as reviewer (for example to review projects developed using Claude Code) in its own disposable container, using same virtual machine and safeguards as Claude Code (see [security model](docs/security-model.md)). Reviewer can run while Claude Code is running in another terminal, provided project is already mounted.

Reviewer runs using its own image and user, without `claude-data` volume, and bind mounts default to read-only (append `:rw` to mount path read-write).

Nothing reviewer stores persists when exiting container (including sign-in, history, sessions and saved approvals), which instructions of reviewer (`CLAUDE.md` or `AGENTS.md`) tell it so review is given in conversation (or written to markdown files in project when mounted read-write).

> Heads-up: requires Colima to be running to build images (see [setup](#setup) step 7).

> Heads-up: managed settings of Claude Code (`assets/managed-settings.json`) do not apply to reviewers, which run commands, make web requests and change read-write bind mounts without asking.

> Heads-up: read-only bind mounts do not prevent exfiltration, so prompt injection found in reviewed project or fetched page can have reviewer send out anything readable in container (including its credentials).

#### Claude Code

> Heads-up: once image has been built, run `claude` in container to start Claude Code and sign in using `/login` (required every time given nothing persists).

> Heads-up: `reviewers/claude/managed-settings.json` allows reading, searching, editing, running commands and making web requests without asking so reviewer behaves like Codex and OpenCode (auto and bypass permissions modes stay disabled).

> Heads-up: reviewer signs out when exiting container, so sign-in is revoked by Anthropic instead of only being discarded (which does not happen when container is killed).

> Heads-up: reviewer uses same model family as Claude Code, so it brings fresh context rather than second opinion from different model.

```console
$ export DOCKER_HOST=unix://$HOME/.colima/claude-code/docker.sock

$ docker build \
  --file reviewers/claude/Dockerfile \
  --tag claude-code-reviewer-claude:latest \
  .

$ utilities/run.sh --reviewer claude $HOME/Code/project
```

#### Codex

> Heads-up: once image has been built, run `codex` in container to start Codex and sign in using device code (required every time given nothing persists).

> Heads-up: reviewer signs out when exiting container, so sign-in is revoked by OpenAI instead of only being discarded (which does not happen when container is killed).

> Heads-up: `reviewers/codex/config.toml` disables Codex sandbox (which cannot run in container, so container is the sandbox), analytics, feedback and update checks, but whether OpenAI trains on what Codex reads is governed by data controls of account used to sign in.

```console
$ export DOCKER_HOST=unix://$HOME/.colima/claude-code/docker.sock

$ docker build \
  --file reviewers/codex/Dockerfile \
  --tag claude-code-reviewer-codex:latest \
  .

$ utilities/run.sh --reviewer codex $HOME/Code/project
```

#### OpenCode

`reviewers/opencode/opencode.json` is expected to be created by user to configure provider (see [config](https://opencode.ai/docs/config/) and [providers](https://opencode.ai/docs/providers/) docs), is gitignored and is copied into image so config is personal and survives upgrades.

`reviewers/opencode/.env` (gitignored) is passed to container in place of `.env`, so variables such as `PROVIDER_BASE_URL` and `PROVIDER_API_KEY` can be referenced in `opencode.json` using `{env:VARIABLE}` syntax.

> Heads-up: never write credentials to `opencode.json` (file is copied into image), reference variables of `reviewers/opencode/.env` instead.

> Heads-up: without provider, OpenCode has no usable model (free models are disabled in `reviewers/opencode/.env.sample`).

> Heads-up: build image again after changing `reviewers/opencode/opencode.json`.

> Heads-up: once image has been built, run `opencode` in container to start OpenCode.

```console
$ cp reviewers/opencode/.env.sample reviewers/opencode/.env

$ nano reviewers/opencode/opencode.json

$ export DOCKER_HOST=unix://$HOME/.colima/claude-code/docker.sock

$ docker build \
  --file reviewers/opencode/Dockerfile \
  --tag claude-code-reviewer-opencode:latest \
  .

$ utilities/run.sh --reviewer opencode $HOME/Code/project
```

### Create alias

Once alias has been created, one can run `claude-code $HOME/Code/project` to start Claude Code.

> Heads-up: replace `$HOME/claude-code-docker` with path to claude-code-docker folder and `$HOME/Code/project` with absolute path to project (more than one path can be specified, append `:ro` to mount path read-only, defaults to `:rw`).

**Use <kbd>Ctrl+D</kbd> to exit container and stop Colima (unless another instance is running).**

```console
$ cat << 'EOF' >> $HOME/.zshrc
# Set claude-code-docker alias
alias claude-code="$HOME/claude-code-docker/utilities/run.sh"
EOF

$ source $HOME/.zshrc
```
