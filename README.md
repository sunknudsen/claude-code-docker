# claude-code-docker

## Build claude-code:latest container

```console
$ colima start \
  --profile claude-code \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  --mount /Users/sunknudsen/Code/superbacked/superbacked-website:w \
  --mount-type virtiofs

$ docker build \
  --file Dockerfile \
  --tag claude-code:latest \
  .
```

## Run Claude Code on Apple silicon

> Heads-up: using `DISABLE_TELEMETRY=1` does not work, see [troubleshooting](https://code.claude.com/docs/en/remote-control#%E2%80%9Dremote-control-is-not-yet-enabled-for-your-account%E2%80%9D).

```console
$ utilities/run.sh /Users/sunknudsen/Code/superbacked/superbacked-website
```