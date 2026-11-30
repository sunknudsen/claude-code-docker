#!/bin/sh

set -e

if [ ! -f /home/claude/.claude/.claude.json ]; then
  cp /usr/share/claude-code-docker/.claude.json /home/claude/.claude/.claude.json
fi

ln --force --symbolic .claude/.claude.json /home/claude/.claude.json

if [ ! -f /home/claude/.claude/CLAUDE.md ]; then
  mkdir -p /home/claude/.claude
  cp /usr/share/claude-code-docker/CLAUDE.md /home/claude/.claude/CLAUDE.md
fi

if [ ! -f /home/claude/.claude/settings.json ]; then
  cp /usr/share/claude-code-docker/settings.json /home/claude/.claude/settings.json
fi

exec "$@"