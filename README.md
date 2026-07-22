# claude-code-docker

## Build claude-code:latest container

```console
$ colima start \
  --profile claude-code \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount-type virtiofs

$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  .
```

## Build claude-code:latest container with Node.js (optional)

> Heads-up: use `--build-arg node_version=<version>` to override default Node.js version.

```console
$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  --target claude-node \
  .
```

## Run Claude Code on Apple silicon

> Heads-up: setting `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` or `DISABLE_TELEMETRY=1` [environment variables](https://code.claude.com/docs/en/env-vars) may break Remote Control, see [troubleshooting](https://code.claude.com/docs/en/remote-control#%E2%80%9Dremote-control-is-not-yet-enabled-for-your-account%E2%80%9D).

```console
$ utilities/run.sh /Users/sunknudsen/Code/superbacked/superbacked-website
```