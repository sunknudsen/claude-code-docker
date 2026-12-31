#!/bin/sh

# Run command, then sign out so sign-in is revoked by Anthropic (not only discarded with container) should
# credentials have leaked during session
status=0
"$@" || status=$?

if claude auth status > /dev/null 2>&1; then
  claude auth logout || echo "Error: cannot sign out of Claude Code (sign-in was not revoked)" >&2
fi

exit "${status}"
