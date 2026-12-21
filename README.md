# claude-code-docker

## Run Claude Code on Apple silicon

This [Docker](https://docs.docker.com/) template is used to run [Claude Code](https://code.claude.com/docs/en/overview) in an isolated container on Apple silicon Mac running macOS.

Containers are isolated from macOS host (only explicitly mounted directories are shared) and run as non-root user with all capabilities dropped. Claude Code data is persisted using `claude-data` volume.

See [security model](docs/security-model.md) for boundaries, safeguards and known residual risks.

## Setup

### Step 1: clone repo

> Heads-up: running `git` will trigger “Command Line Tools” install unless already installed.

> Heads-up: replace `v1.1.1` with desired [release](https://github.com/sunknudsen/claude-code-docker/releases) tag.

```console
$ git clone https://github.com/sunknudsen/claude-code-docker.git

$ cd claude-code-docker

$ git checkout v1.1.1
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

`colima.yaml.sample` caps build cache at 5GB (Docker otherwise keeps build cache of every image build, including ephemeral session images, until pruned), provisions firewall rules and installs security updates in background when virtual machine starts (and daily while it is running).

Firewall rules are enforced by virtual machine (container cannot alter them) and drop container traffic to host and local network (DNS excepted) and all IPv6 traffic, to keep container from reaching services listening on host or local network (Internet access is not restricted and safeguard has limits, see [security model](docs/security-model.md)).

`--mount none` disables Colima default which mounts home directory as writable (requires Colima 0.10.0 or later), given bind mounts are configured by `utilities/run.sh`.

> Heads-up: `utilities/run.sh` refuses to run Claude Code unless firewall rules are enforced by virtual machine.

```console
$ mkdir -p $HOME/.colima/claude-code

$ cp colima.yaml.sample $HOME/.colima/claude-code/colima.yaml

$ colima --profile claude-code start \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount none
```

### Step 8: build claude-code image

Claude Code auto-updates are disabled (`DISABLE_AUTOUPDATER` in `.env`) since container is ephemeral, rebuild image to upgrade Claude Code (see [upgrade](#upgrade)).

Managed settings (`assets/managed-settings.json`, copied to `/etc/claude-code` and not writable by container user) set `allowManagedPermissionRulesOnly` so permission rules saved using “Yes, and don’t ask again” (written to `.claude/settings.local.json` in project) are ignored and Claude Code always asks. Auto and bypass permissions modes are disabled. To pre-approve commands, add `permissions.allow` rules to `assets/managed-settings.json` and rebuild image.

When image includes [Node.js](https://nodejs.org/en), npm prefix is set to `~/.local` so `npm install --global` works as non-root user (globally installed packages do not persist when exiting container) and npm is configured to ignore lifecycle scripts (`NPM_CONFIG_IGNORE_SCRIPTS=true`) so `npm install` behaves like `npm install --ignore-scripts` (use `npm install --ignore-scripts=false` to run scripts when required).

> Heads-up: use `--target claude-node` to include Node.js and `--build-arg node_version=<version>` to override default Node.js version.

```console
$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  .
```

### Step 9: update Docker

Colima virtual machine image ships with Docker and containerd that may be months old (see [upgrade](#upgrade) step 4).

> Heads-up: when security updates are being installed in background (likely on first start), update fails given package manager is locked, run it again after a few minutes.

```console
$ colima --profile claude-code update
```

### Step 10: install AppArmor profile

Profile is Docker default profile extended using rules that prevent container from creating or changing anything named `.git` or `node_modules` in bind mounts (see [security model](docs/security-model.md)) and is loaded by virtual machine on every start.

> Heads-up: requires Colima to be running (see [setup](#setup) step 7).

> Heads-up: `utilities/run.sh` refuses to run Claude Code unless profile is installed and loaded by virtual machine.

```console
$ colima --profile claude-code ssh -- sudo mkdir -p /etc/claude-code-docker

$ colima --profile claude-code ssh -- sudo tee /etc/claude-code-docker/docker-default < apparmor/docker-default > /dev/null

$ colima --profile claude-code ssh -- sudo tee /etc/apparmor.d/claude-code < apparmor/claude-code > /dev/null

$ colima --profile claude-code ssh -- sudo apparmor_parser --replace /etc/apparmor.d/claude-code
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
- **`.git`**: to prevent container from planting git config or hooks that run commands on host, nothing named `.git` can be created or changed in bind mounts, so `git` write commands, `git clone` and `git init` fail in bind mounts and changes must be committed on host
- **`node_modules`**: dependencies are expected to be installed on host, not in container, so nothing named `node_modules` can be created or changed in bind mounts, given changes to dependencies do not show in `git diff` or `git status` and run on host when project is used there (other files and directories ignored by git are not protected)
- **Bind mounts**: bind mounts whose name starts with dot, whose `.git` or `node_modules` is symlink or which are located in `.git` or `node_modules` are refused (safeguards do not apply to them)
- **Network**: to prevent container from reaching services listening on host or local network, `utilities/run.sh` refuses to run unless firewall rules are enforced by virtual machine (see [setup](#setup) step 7)

> Heads-up: replace `$HOME/Code/project` with absolute path to project (more than one path can be specified, append `:ro` to mount path read-only, defaults to `:rw`).

> Heads-up: use `--publish <port>[:<port>]` to publish container port to host (bound to `127.0.0.1`) and `--no-stop` to keep Colima running when exiting container.

> Heads-up: use `--allow-env <path|pattern>` to bypass safeguard for .env files matching path (file or directory) or glob pattern (for example `--allow-env "$HOME/Code/project/.env.*"`, patterns must be quoted and can be specified multiple times and `--allow-env "*"` bypasses safeguard entirely).

> Heads-up: container has unrestricted outbound Internet access, consider using application-layer firewall such as [Little Snitch](https://www.obdev.at/products/littlesnitch/) to monitor outbound connections made by Colima.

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

Run from time to time (not only when new release is published) to keep dependencies, Claude Code and Docker up to date.

### Step 1: upgrade dependencies

```console
$ brew upgrade colima docker docker-buildx lima
```

### Step 2: upgrade repo

> Heads-up: replace `v1.1.1` with desired [release](https://github.com/sunknudsen/claude-code-docker/releases) tag (use `utilities/run.sh --version` to show current version).

```console
$ git fetch

$ git checkout v1.1.1
```

### Step 3: rebuild claude-code image

Rebuilding image automatically upgrades Claude Code.

> Heads-up: requires Colima to be running (see [setup](#setup) step 7).

> Heads-up: use `--target claude-node` if image was built with Node.js (see [setup](#setup) step 8).

```console
$ docker build \
  --file Dockerfile \
  --no-cache \
  --tag claude-code:latest \
  .
```

### Step 4: update Docker

Updates Docker and containerd running in virtual machine.

Security updates of virtual machine (including kernel) are installed in background when virtual machine starts and daily while it is running (upgraded kernel is used on next start), which does not cover Docker and containerd.

> Heads-up: may restart Docker, so exit Claude Code instances first.

> Heads-up: when security updates are being installed in background, update fails given package manager is locked, run it again after a few minutes.

> Heads-up: when updated Docker ships different default AppArmor profile, `utilities/run.sh` refuses to run until claude-code-docker is upgraded to release that includes that profile (see [security model](docs/security-model.md)).

```console
$ colima --profile claude-code update
```

### Step 5: install AppArmor profile

See [setup](#setup) step 10.

```console
$ colima --profile claude-code ssh -- sudo mkdir -p /etc/claude-code-docker

$ colima --profile claude-code ssh -- sudo tee /etc/claude-code-docker/docker-default < apparmor/docker-default > /dev/null

$ colima --profile claude-code ssh -- sudo tee /etc/apparmor.d/claude-code < apparmor/claude-code > /dev/null

$ colima --profile claude-code ssh -- sudo apparmor_parser --replace /etc/apparmor.d/claude-code
```

### Step 6: reclaim disk space

Removes dangling images (previous claude-code images left behind by rebuilds) and build cache (recreated on demand by session image builds and claude-code image rebuilds), then releases freed space to macOS (Colima disk is sparse file, so space is only released once freed blocks are trimmed).

Can also be run on its own (Colima is started and stopped) or from another terminal while Claude Code is running (Colima is left running).

> Heads-up: `claude-data` volume is never touched — it holds Claude Code data and is detached (hence “unused” to Docker) whenever no container is running, so never run `docker volume prune` or `docker system prune --volumes` on claude-code profile.

```console
$ utilities/prune.sh
```

### Step 7: stop Colima

Bind mounts cannot be added while Colima is running, so Colima is stopped and `utilities/run.sh` starts it with bind mounts when needed.

```console
$ colima --profile claude-code stop
```

## Extras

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
