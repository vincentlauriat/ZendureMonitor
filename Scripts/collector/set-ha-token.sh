#!/usr/bin/env bash
# Store a Home Assistant long-lived token in the collector's configuration on the Pi,
# so that it reads the Smart CT through Home Assistant. The token is typed at a hidden
# prompt and sent over ssh's standard input: never on a command line or on screen.
#
# Usage: Scripts/collector/set-ha-token.sh <ssh-host>     (needs passwordless sudo)
set -euo pipefail

HOST="${1:?Usage: set-ha-token.sh <ssh-host>}"
read -rsp "Home Assistant token: " TOKEN; echo
case "$TOKEN" in
  ''|*[!A-Za-z0-9._-]*) echo "✗ Empty token or unexpected characters" >&2; exit 1 ;;
esac

printf '%s\n' "$TOKEN" | ssh "$HOST" 'set -euo pipefail
  IFS= read -r token
  env=/etc/zendure-collector.env
  new="$(sudo mktemp /etc/zendure-collector.env.XXXXXX)"   # 600, root
  { sudo grep -v "^HOME_ASSISTANT_TOKEN=" "$env"; printf "HOME_ASSISTANT_TOKEN=%s\n" "$token"; } | sudo tee "$new" >/dev/null
  sudo mv "$new" "$env"
  sudo systemctl restart zendure-collector.service
  sleep 5
  eval "$(sudo grep -E "^(COLLECTOR_PORT|COLLECTOR_TOKEN)=" "$env")"
  curl -fsS ${COLLECTOR_TOKEN:+-H "Authorization: Bearer $COLLECTOR_TOKEN"} "http://127.0.0.1:${COLLECTOR_PORT:-8899}/health"; echo'
