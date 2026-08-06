#!/usr/bin/env bash
# Install the statusline on one or more remote hosts over ssh.
#
#   ./deploy.sh user@host [user@host ...]
#
# Copies statusline.sh and install.sh to each host and runs the installer there,
# so remote and local installs go through exactly the same code path.
set -uo pipefail

SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)

if [ $# -lt 1 ]; then
  echo "usage: $(basename "$0") user@host [user@host ...]" >&2
  exit 2
fi
for f in statusline.sh install.sh; do
  if [ ! -f "$SELF_DIR/$f" ]; then
    echo "error: $SELF_DIR/$f not found" >&2
    exit 1
  fi
done

failed=0

for host in "$@"; do
  echo "==> $host"

  if ! ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" 'mkdir -p ~/.claude-statusline-install' 2>/dev/null; then
    echo "    ! cannot connect (needs key-based auth, or host is down)"
    failed=$((failed + 1))
    continue
  fi

  if ! scp -q "$SELF_DIR/statusline.sh" "$SELF_DIR/install.sh" \
        "$host:.claude-statusline-install/"; then
    echo "    ! copy failed"
    failed=$((failed + 1))
    continue
  fi

  # The installer prefers the statusline.sh sitting beside it, so the remote
  # never needs network access.
  if ssh "$host" 'bash ~/.claude-statusline-install/install.sh; rc=$?; rm -rf ~/.claude-statusline-install; exit $rc' \
       2>&1 | sed 's/^/    /'; then
    :
  else
    echo "    ! install failed"
    failed=$((failed + 1))
  fi

  echo
done

if [ "$failed" -gt 0 ]; then
  echo "$failed host(s) failed" >&2
  exit 1
fi
echo "all hosts done — restart Claude Code on each to pick up the statusline"
