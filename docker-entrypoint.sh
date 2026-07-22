#!/bin/sh

set -e

if [ ! -f /home/claude/.claude/.claude.json ]; then
  cp /etc/claude/.claude.json /home/claude/.claude/.claude.json
fi

ln --force --symbolic .claude/.claude.json /home/claude/.claude.json

if [ ! -f /home/claude/.claude/CLAUDE.md ]; then
  mkdir -p /home/claude/.claude
  cp /etc/claude/CLAUDE.md /home/claude/.claude/CLAUDE.md
fi

if [ ! -f /home/claude/.claude/settings.json ]; then
  cp /etc/claude/settings.json /home/claude/.claude/settings.json
fi

exec "$@"