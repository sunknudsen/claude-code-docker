# Security model

This document describes what claude-code-docker protects against and how each safeguard works.

Safeguards reduce what compromised container can do but do not guarantee containment: known limits are documented below and others likely exist.

## Threat model

Claude Code runs commands and edits files on behalf of user. Assume everything running in container can be compromised (for example by malicious dependency or by prompt injection hidden in file or web page).

Goals are to:

- Limit what compromised container can read to explicitly mounted directories
- Limit what compromised container can write to explicitly mounted directories and `claude-data` volume
- Prevent compromised container from running commands on macOS host

Protecting mounted projects from Claude Code is not a goal: anything mounted read-write can be read, modified or deleted. Anything readable can be sent over network.

## Boundaries

| Boundary | What it provides |
| --- | --- |
| Colima virtual machine (dedicated `claude-code` profile) | Container shares Linux kernel with virtual machine, not with macOS. Only directories passed to `utilities/run.sh` are shared with virtual machine (`--mount none` disables Colima default which mounts home directory as writable). |
| Container | Runs as non-root user (UID 1001) with all capabilities dropped (`--cap-drop ALL`) and privilege escalation disabled (`--security-opt no-new-privileges:true`). Docker socket is not mounted. |
| Bind mounts | Each directory is mounted at `/home/claude/<basename>` (`/home/<name>/<basename>` for reviewers), read-write by default or read-only using `:ro` (read-only by default or read-write using `:rw` for reviewers). |
| `claude-data` volume | Holds Claude Code data (credentials, settings, instructions, history) and persists across runs. |

### Two escapes to reach host

Reaching macOS beyond shared directories takes two independent escapes: first from container to virtual machine (Linux kernel or container runtime vulnerability), then from virtual machine to host (vulnerability in Apple Virtualization framework or in Lima or Colima components running on host, for example file sharing or networking).

First escape alone is already significant: with root in virtual machine, attacker can write to every directory shared with virtual machine (including those mounted `:ro`, `.git` and `node_modules`, for all running instances), alter firewall rules and AppArmor profile and access containers and volumes of other instances.

Neither escape is needed for what container can do by design (write to mounted directories and reach Internet), see [known residual risks](#known-residual-risks).

## Containment decisions

Colima:

- Dedicated `claude-code` profile so virtual machine is not shared with other Docker workloads
- Virtual machine runs using Apple Virtualization framework (`vmType: vz` in `colima.yaml.sample`) and directories are shared with virtual machine using virtiofs (`mountType: virtiofs`), which `utilities/run.sh` does not check (other than requiring virtiofs when joining running virtual machine)
- `--mount none` unless directories are passed to `utilities/run.sh`, which requires (and checks for) Colima 0.10.0 or later
- Directories passed to `utilities/run.sh` are not saved to `colima.yaml` (`--save-config=false`) and `utilities/run.sh` refuses to run unless `colima.yaml` disables bind mounts (`mounts: null`), so starting Colima without `--mount` shares nothing with virtual machine
- Foreign architecture emulation is disabled (`binfmt: false` in `colima.yaml.sample`), which `utilities/run.sh` does not check
- Virtual machine is not set as active Docker context (`autoActivate: false` in `colima.yaml.sample`), so `docker` commands run in other terminals do not reach it unless `DOCKER_HOST` is set, which `utilities/run.sh` does not check
- Directories cannot be added to running virtual machine: `utilities/run.sh` refuses to start instead of restarting virtual machine used by other instances
- Firewall rules provisioned in virtual machine drop container traffic to host and local network (see [firewall](#firewall-blocks-host-and-local-network))
- Security updates are installed in virtual machine in background and Docker is updated using `colima update` (see [virtual machine updates](#virtual-machine-updates))
- Virtual machine is stopped when exiting container or when `utilities/run.sh` fails or is interrupted while or after starting it (unless another instance is running)

Docker:

- Container runs as non-root user with `--cap-drop ALL` and `--security-opt no-new-privileges:true`
- Container runs under Docker default AppArmor profile extended using rules that deny changes to `.git` and `node_modules` (see [AppArmor profile](#apparmor-profile))
- Container is ephemeral (`--rm`): anything written outside bind mounts and `claude-data` volume is discarded when exiting container
- Docker socket is not mounted
- Images are never pulled from registry (`--pull never`), so image that is missing is reported instead of being downloaded under same name
- Ports are only published when `--publish` is set and are bound to `127.0.0.1`
- Communication between containers is disabled (`icc: false`)
- Session packages (`--package`) are installed in ephemeral session image (package names are validated) which is removed when exiting container, so base image is never modified at runtime
- npm lifecycle scripts are ignored by default when image is built with Node.js (`NPM_CONFIG_IGNORE_SCRIPTS=true`)

Left at defaults (not hardened):

- Root filesystem of container is writable (`--read-only` is not set), writes are discarded when exiting container
- Docker default seccomp profile applies (no custom seccomp profile)
- Internet access is not restricted (see [known residual risks](#known-residual-risks))

## Safeguards

### Symlinks cannot be mounted

`utilities/run.sh` refuses to mount path that differs from its physical path (path is symlink, is reached through symlink or uses different letter case) and shows physical path to use instead.

Without safeguard, compromised container with access to directory could replace one of its subdirectories with symlink to any directory on host (for example `$HOME/Library/LaunchAgents`), which would be mounted read-write next time user mounts that subdirectory.

### Home directory and `$HOME/.envs` cannot be mounted

`utilities/run.sh` refuses to mount home directory (or one of its parents) and `$HOME/.envs` (or one of its subdirectories), using physical paths so symlinks cannot be used to work around check.

As failsafe, `utilities/run.sh` also refuses to run when these directories are found shared with virtual machine once started (or when virtual machine cannot be reached), which covers Colima sharing them regardless of `mounts: null` and joining running virtual machine that was not started using `utilities/run.sh`.

Limits:

- **Other directories**: other directories found shared with virtual machine (for example those of other instances) are not compared to those passed to `utilities/run.sh`

### Directories containing `.env` files cannot be mounted

Mounting directory that contains `.env` or `.env.*` files (`.env.sample` and `.env.example` are allowed) is refused to prevent leaking secrets to Claude.

`utilities/relocate-dotenv.sh` moves files to `$HOME/.envs/<project>` and replaces them with symlinks, which resolve on host but are dangling in container.

`--allow-env <path|pattern>` bypasses safeguard for matching files.

Limits:

- **Other secrets**: check is name-based, so secrets stored in other files (private keys, `credentials.json`, `.npmrc`, etc…) are not detected
- **Files created afterwards**: check runs when starting container, so `.env` files created afterwards are not detected

### `.git` cannot be created or changed

Git trusts `.git/config` and `.git/hooks`. Without safeguard, compromised container could plant settings that execute commands (for example `core.fsmonitor`, `core.sshCommand`, hooks, pager, filter and diff drivers or aliases) which would run on macOS host next time git is used there (CLI, shell prompt or editor), bypassing container and virtual machine boundaries without any exploit.

Read-only mount (root of bind mount):

- `.git` found at root of each read-write bind mount is mounted read-only (read-only mount of directory holds whatever spelling is used to reach it)
- Whole `.git` is mounted (not only `config` and `hooks`) since mount point itself cannot be renamed or removed
- Read-only mount is not added when `.git` does not exist (Docker would otherwise create empty `.git` on host) and is skipped for `:ro` bind mounts (redundant)

AppArmor rules (any depth, see [AppArmor profile](#apparmor-profile)):

- Rules cover what read-only mount cannot: `.git` that does not exist yet, repositories nested in subdirectories and worktree and submodule pointers (`.git` files, whose read-only mount can be worked around using another letter case)
- Rules deny creating, changing, renaming, linking and removing anything named `.git` (directory, file or symlink)
- Rules match any spelling macOS file system (APFS) treats as identical (any letter case, for example `.GIT`)
- Read-write bind mounts whose `.git` is symlink are refused (rules would not protect target of symlink)

In bind mounts, `git` commands that only read (for example `git diff`, `git log` and `git status`) work, while commands that write to `.git` (for example `git add`, `git commit` and `git switch`) and commands that create repositories (`git clone` and `git init`) fail. Outside bind mounts (for example `git clone` in `/tmp`), they work given nothing there is shared with host. In linked worktrees, git directory is not mounted so `git` commands do not work at all. Changes are left in working tree and committed on host.

There is no option to disable safeguard.

Limits:

- **Bare repositories**: container can create directory that git treats as repository without `.git` (directory containing `HEAD`, `objects`, `refs` and `config`), which only matters when git runs in that directory on host, set `safe.bareRepository` to `explicit` in host git config to ignore these
- **Files referenced by protected config**: when `.git/config` points to files in working tree (for example `core.hooksPath` set to `.husky/_` by husky, `include.path` or `core.attributesFile`), container can modify these files, which applies whenever git is used in project on host
- **Symlinks in `.git`**: when `.git` contains symlink that points to working tree (for example `.git/hooks` linked to `.githooks`), container can modify its target, which applies whenever git is used in project on host
- **Other file systems**: bind mounts located on file systems that treat other names as identical to `.git` (other than spellings above) are not covered

### `node_modules` cannot be created or changed

Dependencies are expected to be installed on host, not in container. Without safeguard, container could change dependencies in `node_modules`, which are ignored by git (so changes do not show in `git diff` or `git status`) and run on host when project is used there.

Read-only mount (root of bind mount):

- `node_modules` found at root of each read-write bind mount is mounted read-only (read-only mount of directory holds whatever spelling is used to reach it)
- Read-only mount is not added when `node_modules` does not exist (Docker would otherwise create empty `node_modules` on host) and is skipped for `:ro` bind mounts (redundant)

AppArmor rules (any depth, see [AppArmor profile](#apparmor-profile)):

- Rules cover what read-only mount cannot: `node_modules` that does not exist yet and `node_modules` of packages nested in subdirectories
- Rules deny creating, changing, renaming, linking and removing anything named `node_modules` (directory, file or symlink)
- Rules match any spelling macOS file system (APFS) treats as identical (any letter case and `ſ` in place of `s`, for example `NODE_MODULES` or `node_moduleſ`)
- Read-write bind mounts whose `node_modules` is symlink are refused (rules would not protect target of symlink)

In bind mounts, dependencies can be read and run, while commands that write to `node_modules` (for example `npm install` or tools that keep cache in `node_modules`) fail. Outside bind mounts (for example `npm install --global` or `npm install` in `/tmp`), they work given nothing there is shared with host. Dependencies are installed on host.

There is no option to disable safeguard.

Limits:

- **Other ignored files**: other files and directories ignored by git (for example build output, virtual environments or ignored config files) are not covered, so container can change them without changes showing in `git diff` or `git status`
- **Tracked files**: changes that show in git still run on host when project is used there, so reviewing them remains necessary
- **Symlinks to working tree**: when `node_modules` is symlink in subdirectory or contains symlinks that point to working tree (for example workspace packages), container can modify their targets, which host loads as dependencies
- **Other file systems**: bind mounts located on file systems that treat other names as identical to `node_modules` (other than spellings above) are not covered

### AppArmor profile

Container runs under Docker default AppArmor profile (`docker-default`) extended using deny rules found at end of `apparmor/claude-code`.

- Rules only deny (checked by `utilities/run.sh`) and apply to every directory of home directory of container whose name does not start with dot, which includes bind mounts
- `apparmor/docker-default` is Docker default profile, rendered from template of [moby/profiles](https://github.com/moby/profiles/blob/main/apparmor/template.go) used by Docker (v0.3.1, Docker 29.10.2)
- `apparmor/claude-code` is profile container runs under: `apparmor/docker-default` under another name, extended using deny rules (both profiles only differ by name and by these rules)
- Both files are installed in virtual machine (see setup section of [README](../README.md)) and profile is loaded by virtual machine on every start
- Docker refuses to start container when profile is not loaded

So container does not run under profile weaker than Docker default, `utilities/run.sh` refuses to run unless:

- `apparmor/claude-code` only differs from `apparmor/docker-default` by name and by added deny rules, comments and empty lines
- Files installed in virtual machine (`/etc/claude-code-docker/docker-default` and `/etc/apparmor.d/claude-code`) are identical to `apparmor/docker-default` and `apparmor/claude-code`
- Profile loaded in virtual machine kernel is identical to installed profile
- `docker-default` profile loaded in virtual machine kernel by Docker is identical to `apparmor/docker-default`

`apparmor/check.sh` runs last two checks in virtual machine by compiling installed files and comparing their hashes with hashes of profiles loaded in kernel.

Limits:

- **Docker updates**: when Docker changes its default profile, `utilities/run.sh` refuses to run until `apparmor/docker-default` is updated (see upgrade section of [README](../README.md))
- **Virtual machine updates**: when security updates change AppArmor packages of virtual machine while it is running, hashes may differ until it is restarted (`utilities/run.sh` refuses to run until then)
- **Parent directories**: directories that contain `.git` or `node_modules` (other than root of bind mount) can be renamed or moved, which relocates protected content without changing it
- **Bind mounts whose name starts with dot**: rules do not apply to them, so `utilities/run.sh` refuses to mount them
- **Bind mounts located in `.git` or `node_modules`**: rules only see path in container, so `utilities/run.sh` refuses to mount them
- **Other containers**: profile only applies to containers started by `utilities/run.sh`

### Firewall blocks host and local network

Without safeguard, container could connect to services listening on host (including those bound to localhost, through virtual machine gateway) and on local network, such as development servers, databases and routers.

Firewall rules (nftables, provisioned by Colima using `provision` in `colima.yaml`, see `colima.yaml.sample` and setup section of [README](../README.md)) are enforced by virtual machine on traffic forwarded from containers:

- Replies to established connections are accepted
- DNS (port 53) is accepted to resolver provided by Colima (`192.168.5.1`) only
- Traffic to private (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), link-local (`169.254.0.0/16`) and carrier-grade NAT (`100.64.0.0/10`) ranges is dropped
- All IPv6 traffic is dropped

Rules live in virtual machine, outside container, which runs without capabilities and cannot alter them. `utilities/run.sh` checks that rules are found in `colima.yaml` before starting (or joining) Colima and that rules are enforced by virtual machine afterwards and refuses to run otherwise.

Traffic between containers is not forwarded by virtual machine, so rules do not apply to it. Docker blocks it instead (`icc: false` in `docker` section of `colima.yaml`), which keeps container from reaching services listening in other containers (for example Claude Code instance and reviewer running at same time) and which `utilities/run.sh` checks the same way.

Limits:

- **Internet access**: Internet access is not restricted (see [known residual risks](#known-residual-risks))
- **Services on virtual machine**: rules apply to traffic forwarded by virtual machine, so services listening on it are not covered
- **Resolver address**: address is set by Colima, so name resolution fails in container if it changes (compare with `nameserver` in `/etc/resolv.conf` of virtual machine)
- **Other Docker networks**: IPv4 rules and `icc: false` apply to default Docker bridge (`docker0`), so IPv4 traffic of containers attached to other networks is not covered
- **Other address ranges**: host or local network using addresses outside listed ranges (for example public addresses) is not covered
- **Check**: check matches IPv4 and IPv6 jump and drop rules, not full rule set (rules added before drop rule are not checked)
- **Changes to `colima.yaml`**: rules are provisioned when virtual machine starts, so changes made while Colima is running apply on next start

### Virtual machine updates

Kernel and Docker running in virtual machine are what container must escape first and Colima virtual machine image ships with packages that may be months old.

- Security updates: provision script in `colima.yaml.sample` starts `unattended-upgrade` in background whenever virtual machine starts (installing `unattended-upgrades` package first when missing), which installs Ubuntu security updates without delaying `utilities/run.sh`. Upgraded kernel is used on next virtual machine start. Package also enables Ubuntu daily update schedule, so security updates are installed daily while virtual machine stays up.
- Docker and containerd: `colima --profile claude-code update` updates them on demand (they come from Docker repository and are not covered by security updates), see upgrade section of [README](../README.md). Instances should be exited first given updating Docker may restart it.

Virtual machine contacts Ubuntu and Docker package repositories (`ports.ubuntu.com` and `download.docker.com`) to refresh package lists, which shows up in application-layer firewall on host.

Limits:

- **Unverified updates**: nothing checks that security updates succeeded (for example when offline) and `utilities/run.sh` does not wait for them
- **Kernel**: virtual machine runs previous kernel until restarted
- **Docker and containerd**: Docker and containerd are only updated when `colima update` is run
- **Other updates**: updates that are not security updates (and Docker plugins such as buildx) are not installed
- **Interrupted updates**: virtual machine can be stopped while updates are being installed, in which case recovery relies on `unattended-upgrades` repairing interrupted installs on next run

### Sessions start with permission prompts enforced

Managed settings (`assets/managed-settings.json`, copied to `/etc/claude-code` and not writable by container user):

- Set `allowManagedHooksOnly` so hooks found in user or project settings (which could approve tool calls without asking) do not run
- Set `allowManagedPermissionRulesOnly` so permission rules saved using “Yes, and don’t ask again” are ignored and Claude Code always asks
- Set `permissions.defaultMode` to `default` so sessions start in mode that asks, whatever mode is saved in user or project settings (accept edits mode can still be selected during session)
- Disable auto and bypass permissions modes

Permission prompts are enforced by Claude Code, not by container: they reduce risk of unwanted actions but are not security boundary.

Limits:

- **Managed settings of organization**: Claude Code only applies managed settings of highest-ranked source, so when account belongs to organization that delivers its own managed settings (Team or Enterprise plans), managed settings of image are ignored
- **Other settings**: settings that run commands without asking (for example MCP servers or `apiKeyHelper`) are not restricted (see [known residual risks](#known-residual-risks))

### Reviewers

Claude Code, Codex and OpenCode can be run as reviewers using `utilities/run.sh --reviewer <name>` (`reviewers/claude`, `reviewers/codex` and `reviewers/opencode`, see extras section of [README](../README.md)), each in its own disposable container.

- Reviewers run in same virtual machine as Claude Code and go through same checks, so safeguards enforced outside agent (bind mount checks, read-only mounts, AppArmor profile, firewall and container restrictions) apply to them
- Each reviewer has its own image and user (Claude Code reviewer shares user name with Claude Code, Claude Code is not installed in other reviewers and users share UID 1001 with Claude Code, so separation comes from containers) and bind mounts are mounted at `/home/<name>/<basename>` (AppArmor rules apply to every home directory)
- `claude-data` volume is not mounted and `reviewers/<name>/.env` is passed in place of `.env`, so reviewers cannot read Claude Code data or variables and Claude Code cannot read variables of reviewers
- Bind mounts default to read-only (`:rw` mounts them read-write)
- No volume is mounted, so nothing reviewers store persists when exiting container (sign-ins, history, sessions and saved approvals are discarded)
- Claude Code and Codex reviewers sign out when exiting container (`docker-entrypoint.sh` of reviewer runs shell, then signs out), so sign-in is revoked by provider instead of only being discarded, which limits how long leaked credentials stay usable
- Claude Code reviewer uses its own managed settings (`reviewers/claude/managed-settings.json` in place of `assets/managed-settings.json`), which allow reading, searching, editing, running commands and making web requests without asking so it behaves like other reviewers, while hooks and permission rules found in user or project settings are still ignored and auto and bypass permissions modes stay disabled
- `reviewers/claude/CLAUDE.md`, `reviewers/codex/AGENTS.md` and `reviewers/opencode/AGENTS.md` carry same instructions as `assets/CLAUDE.md` and tell reviewers to give review in conversation, or to write context worth keeping to markdown files in project when mounted read-write

Limits:

- **Permissions**: `assets/managed-settings.json` does not apply to reviewers (Codex and OpenCode use their default permissions and Claude Code reviewer is allowed same actions by its own managed settings), so reviewers may run commands (which have Internet access), make web requests or change read-write bind mounts without asking (rules added to `reviewers/opencode/opencode.json` can be overridden by config found in bind mounts)
- **Exfiltration**: read-only bind mounts do not prevent exfiltration, so prompt injection found in reviewed project or fetched page can have reviewer send out anything readable in container, including its credentials (sign-in or variables of `reviewers/<name>/.env`)
- **Sign-out**: sign-out only runs when shell exits (not when container is killed) and only revokes sign-in found in container, so compromised reviewer can remove its credentials to skip sign-out and keep copy sent elsewhere usable, and credentials stay usable during session either way
- **Codex sandbox**: Codex sandbox (bubblewrap) is disabled (`sandbox_mode = "danger-full-access"` in `reviewers/codex/config.toml`) given it requires user namespaces and mounts which container denies, so container is the sandbox
- **Cross-agent prompt injection**: compromised agent with access to read-write bind mount may coerce other agents into misbehaving by planting instructions or config files in it
- **Shared virtual machine**: reviewers and Claude Code instances share virtual machine, so what first escape gives attacker (see [two escapes to reach host](#two-escapes-to-reach-host)) applies across them
- **Shared projects**: reviewer mounted read-write can overwrite changes made by Claude Code instance running on same project (and vice versa)

### Stale image detection

`utilities/run.sh` refuses to run image whose version does not match repo version, so safeguards that depend on image (managed settings) are not silently outdated. Only version is compared, so image built from other changes to repo at same version is not detected (rebuild image after changing `Dockerfile`, `assets` or `reviewers`). Instructions and settings are copied to `claude-data` volume on first run only, so rebuilding image does not update them on existing installs.

### Instructions

`assets/CLAUDE.md` tells Claude not to run `git` write commands, not to install dependencies in bind mounts and not to modify files using scripts or shell commands so each change can be reviewed. Instructions are advisory: compromised agent can ignore them, which is why `.git` and `node_modules` safeguards are enforced by read-only mounts and AppArmor profile.

## Known residual risks

What compromised container can do by design:

- **Internet access is not restricted**: container has outbound Internet access, so anything readable in container (mounted projects, `claude-data` volume, variables from `.env` passed using `--env-file`) can be exfiltrated. Consider using application-layer firewall such as [Little Snitch](https://www.obdev.at/products/littlesnitch/) on host to monitor outbound connections made by Colima (firewall sees traffic of virtual machine as whole instead of individual containers and cannot prevent exfiltration through allowed destinations)
- **Working tree is trusted by host tools**: container can write files that execute when used on host (source code, package scripts, Makefiles, `.gitattributes`, `.gitmodules`, editor tasks and settings, `.envrc`, etc…), including by editor extensions that load config or plugins from project. Review changes before running anything on host, keeping in mind that changes to files ignored by git (other than `node_modules`, which cannot be changed) do not show in `git diff` or `git status`
- **Terminal is shared with host**: container output is interpreted by terminal emulator running on host, so compromised container can use escape sequences supported by emulator, for example to write to clipboard (so that command is pasted in host shell), read clipboard (when emulator allows it), disguise links (text shows one URL while click opens another) or have emulator reply to queries (reply is typed in terminal as if entered by user). Reading clipboard should be refused by emulator (in iTerm2, set “Allow sending of clipboard contents?” to “Never” in Settings → General → Selection, given iTerm2 otherwise asks every time container requests clipboard). Writing to clipboard is what Claude Code relies on to copy text, so disabling it is left to sensitive use cases (in iTerm2, uncheck “Applications in terminal may access clipboard” in Settings → General → Selection, which Claude Code `/terminal-setup` enables), after which Claude Code `/copy` and copy on select no longer reach clipboard of host and text is copied using emulator instead (in iTerm2, hold Option while selecting text). Links and replies to queries cannot be disabled, so check what is clicked or pasted after session
- **This repo can be modified when mounted**: when claude-code-docker itself is mounted, container can modify `utilities/run.sh`, `Dockerfile`, `assets` and `reviewers`, which run on host or define next image, review diff before running or rebuilding
- **`claude-data` volume persists and is shared**: compromised session can tamper with settings, instructions and other data used by later sessions and by other running instances, including settings that make Claude Code run commands without asking when session starts (for example MCP servers or `apiKeyHelper`), so compromise of one session carries over to projects mounted in later sessions
- **Published ports are reachable from host**: `--publish` exposes container port to host (bound to `127.0.0.1` so port is not exposed to local network), only publish what is needed

What is trusted by design:

- **Existing `.git` is trusted as found**: safeguard does not inspect config or hooks already present in `.git` when container starts (for example when project was used without safeguard), inspect `.git/config` and `.git/hooks` on host when in doubt
- **Supply chain is trusted**: image build trusts Debian packages, Claude Code installer, Node.js release and installers of reviewers (Claude Code, Codex and OpenCode), while session packages run as root when building session image

What requires vulnerability:

- **Read-only is enforced by container, not virtual machine**: directories are shared with virtual machine as writable, including those mounted `:ro`, `.git` and `node_modules`, so virtual machine or container runtime escape defeats read-only mounts
- **Running instances share virtual machine**: directories mounted for one instance are visible to virtual machine used by all instances (containers only see their own bind mounts)
- **Virtual machine and container escapes are out of scope**: kernel, Docker, Lima, Colima and Apple Virtualization framework vulnerabilities are out of scope, keep macOS, dependencies and virtual machine upgraded (see upgrade section of [README](../README.md))
