# claude-code-docker

## Run Claude Code on Apple silicon

This [Docker](https://docs.docker.com/) template is used to run [Claude Code](https://code.claude.com/docs/en/overview) in an isolated container on Apple silicon Mac running macOS.

Containers are isolated from macOS host (only explicitly mounted directories are shared) and run as non-root user with all capabilities dropped. Claude Code data is persisted using `claude-data` volume.

If you wish to support this project, please star [repo](https://github.com/sunknudsen/claude-code-docker) and consider a [donation](https://sunknudsen.com/donate).

## Setup

### Step 1: clone repo

> Heads-up: running `git` will trigger “Command Line Tools” install unless already installed.

```console
$ git clone https://github.com/sunknudsen/claude-code-docker.git

$ cd claude-code-docker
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

```console
$ colima start \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount-type virtiofs \
  --profile claude-code
```

### Step 8: build claude-code image

> Heads-up: use `--target claude-node` to include [Node.js](https://nodejs.org/en) and `--build-arg node_version=<version>` to override default Node.js version.

```console
$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  .
```

## Usage

**Use <kbd>Ctrl+D</kbd> to exit container and stop Colima (unless another instance is running).**

### Run Claude Code

> Heads-up: replace `$HOME/Code/project` with absolute path to project (more than one path can be specified).

> Heads-up: use `--publish <port>[:<port>]` to publish container port to host and `--no-stop` to keep Colima running when exiting container.

> Heads-up: to prevent leaking secrets to Claude, mounting directories that contain `.env` file(s) is refused (`.env.sample` and `.env.example` are ignored).

> Heads-up: use `--allow-env <path|pattern>` to bypass safeguard for .env file(s) matching path (file or directory) or glob pattern (for example `--allow-env "$HOME/Code/project/.env.*"`, patterns must be quoted and can be specified multiple times, and `--allow-env "*"` bypasses safeguard entirely).

```console
$ utilities/run.sh $HOME/Code/project
```

### Run Claude Code on project that contains .env file(s)

> Heads-up: replace `$HOME/Code/project` with absolute path to project.

> Heads-up: relocate-dotenv.sh moves .env file(s) to `$HOME/.envs/project` and replaces file(s) with symlinks and, given symlink target(s) resolve on host but are dangling in container, secrets keep working on macOS while remaining unreadable by Claude.

> Heads-up: run.sh offers to run relocate-dotenv.sh when shell is interactive and `--dry-run` shows which .env file(s) would be relocated without relocating file(s).

```console
$ utilities/relocate-dotenv.sh $HOME/Code/project
```

### Run Claude Code with session packages

> Heads-up: replace `gnupg` with desired package (more than one package can be specified) and `$HOME/Code/project` with absolute path to project.

> Heads-up: session packages are installed in ephemeral session image which is automatically removed when exiting container.

```console
$ utilities/run.sh --package gnupg $HOME/Code/project
```

### Run more than one instance of Claude Code simultaneously

Running more than one instance simultaneously enables concurrent Claude Code conversations, each focused on different area of project(s) (for example, one conversation working on app and another working on API).

> Heads-up: replace `$HOME/Code/app` and `$HOME/Code/api` with absolute paths to projects.

> Heads-up: Claude Code does not coordinate work across instances, so conflicts can arise when two conversations edit same files (consider using [git worktrees](https://code.claude.com/docs/en/common-workflows#run-parallel-sessions-with-worktrees) when conversations work on same area of project(s)).

> Heads-up: instances share Colima which is stopped when exiting last container.

> Heads-up: given bind mounts cannot be added to running Colima, run all instances using same paths.

```console
$ utilities/run.sh $HOME/Code/app $HOME/Code/api

$ utilities/run.sh $HOME/Code/app $HOME/Code/api
```

## Upgrade

### Step 1: upgrade dependencies

```console
$ brew upgrade colima docker docker-buildx
```

### Step 2: upgrade repo

```console
$ git pull
```

### Step 3: rebuild claude-code image

> Heads-up: requires Colima to be running (see [setup](#setup) step 7).

> Heads-up: rebuilding image will automatically upgrade Claude Code.

> Heads-up: use `--target claude-node` if image was built with Node.js (see [setup](#setup) step 8).

```console
$ docker build \
  --file Dockerfile \
  --no-cache \
  --tag claude-code:latest \
  .
```

### Step 4: remove dangling images

```console
$ docker image prune
```

## Extras

### Create alias

> Heads-up: replace `$HOME/claude-code-docker` with path to claude-code-docker folder and `$HOME/Code/project` with absolute path to project (more than one path can be specified).

Once alias has been created, one can run `claude-code $HOME/Code/project` to start Claude Code.

**Use <kbd>Ctrl+D</kbd> to exit container and stop Colima (unless another instance is running).**

```console
$ cat << 'EOF' >> $HOME/.zshrc
# Set claude-code-docker alias
alias claude-code="$HOME/claude-code-docker/utilities/run.sh"
EOF

$ source $HOME/.zshrc
```
