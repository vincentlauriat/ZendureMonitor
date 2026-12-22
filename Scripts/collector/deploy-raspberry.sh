#!/usr/bin/env bash
# Install or update the Zendure 24/7 collector on a Raspberry Pi over ssh.
#
# Usage: Scripts/collector/deploy-raspberry.sh <ssh-host> [env-file]
#   <ssh-host>  ssh alias or user@host of the Pi (it must reach the SolarFlow on the LAN)
#   [env-file]  local file copied to /etc/zendure-collector.env (first install only;
#               an existing /etc/zendure-collector.env is kept unless one is given)
#
# Then point ZendureMonitor at it: Settings → History 24/7 → "<pi>:8897".
set -euo pipefail

HOST="${1:?Usage: deploy-raspberry.sh <ssh-host> [env-file]}"
ENV_FILE="${2:-}"
DIR="$(cd "$(dirname "$0")" && pwd)"

echo "→ Copying collector to $HOST"
scp -q "$DIR/zendure-collector.py" "$DIR/zendure-collector.service" "$HOST:/tmp/"
if [ -n "$ENV_FILE" ]; then
  scp -q "$ENV_FILE" "$HOST:/tmp/zendure-collector.env"
fi

ssh "$HOST" 'set -euo pipefail
  sudo install -d -m 755 /opt/zendure-collector
  sudo install -m 644 /tmp/zendure-collector.py /opt/zendure-collector/zendure-collector.py
  sudo install -m 644 /tmp/zendure-collector.service /etc/systemd/system/zendure-collector.service
  if [ -f /tmp/zendure-collector.env ]; then
    # 600 : le fichier peut porter COLLECTOR_TOKEN (systemd le lit en root).
    sudo install -m 600 -o root -g root /tmp/zendure-collector.env /etc/zendure-collector.env
    rm -f /tmp/zendure-collector.env
  fi
  test -f /etc/zendure-collector.env || { echo "✗ /etc/zendure-collector.env missing (pass an env file)" >&2; exit 1; }
  # Une configuration plus ancienne peut être lisible par tous.
  sudo chmod 600 /etc/zendure-collector.env
  rm -f /tmp/zendure-collector.py /tmp/zendure-collector.service
  sudo systemctl daemon-reload
  sudo systemctl enable --now zendure-collector.service
  sudo systemctl restart zendure-collector.service
  sleep 3
  systemctl is-active zendure-collector.service
  eval "$(sudo grep -E "^(COLLECTOR_PORT|COLLECTOR_TOKEN)=" /etc/zendure-collector.env)"
  curl -fsS ${COLLECTOR_TOKEN:+-H "Authorization: Bearer $COLLECTOR_TOKEN"} "http://127.0.0.1:${COLLECTOR_PORT:-8899}/health"; echo'
