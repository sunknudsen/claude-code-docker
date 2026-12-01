# claude-code-docker

## Run Claude Code on Apple silicon

This [Docker](https://docs.docker.com/) template is used to run [Claude Code](https://code.claude.com/docs/en/overview) in an isolated container on Apple silicon Mac running macOS.

Containers are isolated from macOS host (only explicitly mounted directories are shared) and run as non-root user with all capabilities dropped. Claude Code data is persisted using `claude-data` volume.

If you wish to support this project, please star [repo](https://github.com/sunknudsen/claude-code-docker) and consider a [donation](https://sunknudsen.com/donate).

## Setup

### Step 1: clone repo

> Heads-up: running `git` will trigger “Command Line Tools” install unless already installed.

> Heads-up: replace `v1.1.0` with desired [release](https://github.com/sunknudsen/claude-code-docker/releases) tag.

```console
$ git clone https://github.com/sunknudsen/claude-code-docker.git

$ cd claude-code-docker

$ git checkout v1.1.0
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

### Step 7: start [Colima](https://github.com/abiosoft/colima)

> Heads-up: `--mount none` disables Colima default which mounts home directory as writable (requires Colima 0.10.0 or later), bind mounts are configured by `utilities/run.sh`.

```console
$ colima start \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount none \
  --profile claude-code
```

### Step 8: cap build cache

> Heads-up: Docker keeps build cache of every image build (including ephemeral session images) until pruned, so cache grows unbounded — cap makes BuildKit delete least recently used cache once total exceeds budget (images, containers and volumes are not affected). Applies on next Colima start.

Edit `$HOME/.colima/claude-code/colima.yaml` and replace `docker: {}` with following.

```yaml
docker:
  builder:
    gc:
      enabled: true
      defaultKeepStorage: 5GB
```

### Step 9: build claude-code image

> Heads-up: Claude Code auto-updates are disabled (`DISABLE_AUTOUPDATER` in `.env`) since container is ephemeral, rebuild image to upgrade Claude Code (see [upgrade](#upgrade)).

> Heads-up: managed settings (`assets/managed-settings.json`, copied to `/etc/claude-code` and not writable by container user) set `allowManagedPermissionRulesOnly` so permission rules saved using “Yes, and don’t ask again” (written to `.claude/settings.local.json` in project) are ignored and Claude Code always asks, and disable auto and bypass permissions modes. To pre-approve commands, add `permissions.allow` rules to `assets/managed-settings.json` and rebuild image.

> Heads-up: use `--target claude-node` to include [Node.js](https://nodejs.org/en) and `--build-arg node_version=<version>` to override default Node.js version.

> Heads-up: npm prefix is set to `~/.local` so `npm install --global` works as non-root user (globally installed packages do not persist when exiting container).

> Heads-up: npm is configured to ignore lifecycle scripts (`NPM_CONFIG_IGNORE_SCRIPTS=true`) so `npm install` behaves like `npm install --ignore-scripts` (use `npm install --ignore-scripts=false` to run scripts when required).

```console
$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  .
```

## Usage

**Use <kbd>Ctrl+D</kbd> to exit container and stop Colima (unless another instance is running).**

### Run Claude Code

> Heads-up: replace `$HOME/Code/project` with absolute path to project (more than one path can be specified, append `:ro` to mount path read-only, defaults to `:rw`).

> Heads-up: use `--publish <port>[:<port>]` to publish container port to host and `--no-stop` to keep Colima running when exiting container.

> Heads-up: to prevent leaking secrets to Claude, mounting directories that contain `.env` files (`.env.sample` and `.env.example` are ignored), home directory (or one of its parents) and `$HOME/.envs` (or one of its subdirectories) is refused.

> Heads-up: use `--allow-env <path|pattern>` to bypass safeguard for .env files matching path (file or directory) or glob pattern (for example `--allow-env "$HOME/Code/project/.env.*"`, patterns must be quoted and can be specified multiple times, and `--allow-env "*"` bypasses safeguard entirely).

```console
$ utilities/run.sh $HOME/Code/project
```

### Run Claude Code with session packages

> Heads-up: replace `gnupg` with desired package (more than one package can be specified) and `$HOME/Code/project` with absolute path to project.

> Heads-up: session packages are installed in ephemeral session image which is automatically removed when exiting container.

```console
$ utilities/run.sh --package gnupg $HOME/Code/project
```

### Run Claude Code without bind mounts

> Heads-up: no host directories are shared and files created in container do not persist when exiting container (Claude Code data is persisted using `claude-data` volume).

```console
$ utilities/run.sh
```

## Upgrade

### Step 1: upgrade dependencies

```console
$ brew upgrade colima docker docker-buildx
```

### Step 2: upgrade repo

> Heads-up: replace `v1.1.0` with desired [release](https://github.com/sunknudsen/claude-code-docker/releases) tag (use `utilities/run.sh --version` to show current version).

```console
$ git fetch

$ git checkout v1.1.0
```

### Step 3: rebuild claude-code image

> Heads-up: requires Colima to be running (see [setup](#setup) step 7).

> Heads-up: rebuilding image will automatically upgrade Claude Code.

> Heads-up: use `--target claude-node` if image was built with Node.js (see [setup](#setup) step 9).

```console
$ docker build \
  --file Dockerfile \
  --no-cache \
  --tag claude-code:latest \
  .
```

### Step 4: reclaim disk space

> Heads-up: rebuilding image leaves previous image dangling and new build cache behind, see [maintenance](#maintenance).

```console
$ utilities/prune.sh
```

## Maintenance

### Reclaim disk space

> Heads-up: can be run from another terminal while Claude Code is running (Colima is left running) or on its own (Colima is started and stopped).

> Heads-up: `claude-data` volume is never touched — it holds Claude Code data and is detached (hence “unused” to Docker) whenever no container is running, so never run `docker volume prune` or `docker system prune --volumes` on claude-code profile.

Removes dangling images (previous claude-code images left behind by rebuilds) and build cache (recreated on demand by session image builds and claude-code image rebuilds), then releases freed space to macOS (Colima disk is sparse file, so space is only released once freed blocks are trimmed).

```console
$ utilities/prune.sh
```

## Extras

### Create alias

> Heads-up: replace `$HOME/claude-code-docker` with path to claude-code-docker folder and `$HOME/Code/project` with absolute path to project (more than one path can be specified, append `:ro` to mount path read-only, defaults to `:rw`).

Once alias has been created, one can run `claude-code $HOME/Code/project` to start Claude Code.

**Use <kbd>Ctrl+D</kbd> to exit container and stop Colima (unless another instance is running).**

```console
$ cat << 'EOF' >> $HOME/.zshrc
# Set claude-code-docker alias
alias claude-code="$HOME/claude-code-docker/utilities/run.sh"
EOF

$ source $HOME/.zshrc
```
