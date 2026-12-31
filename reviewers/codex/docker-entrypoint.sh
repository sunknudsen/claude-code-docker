#!/bin/sh

# Run command, then sign out so sign-in is revoked by OpenAI (not only discarded with container) should
# credentials have leaked during session
status=0
"$@" || status=$?

if [ -f /home/codex/.codex/auth.json ]; then
  codex logout || echo "Error: cannot sign out of Codex (sign-in was not revoked)" >&2
fi

exit "${status}"
