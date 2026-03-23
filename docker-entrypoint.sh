#!/bin/sh

set -e

if [ ! -f /home/claude/.claude/.claude.json ]; then
  cp /etc/claude/.claude.json /home/claude/.claude/.claude.json
fi

ln --force --symbolic /home/claude/.claude/.claude.json /home/claude/.claude.json

if [ ! -f /home/claude/.claude/CLAUDE.md ]; then
  mkdir -p /home/claude/.claude
  cp /etc/claude/CLAUDE.md /home/claude/.claude/CLAUDE.md
fi

exec "$@"