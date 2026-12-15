#!/bin/bash
# Refreshes the connector lists that ship with the app (app/DshIOS/Connectors), which the 连接器
# page shows until it has read the Fish Pocket service's own (ConnectorCatalog). Run before a
# release: it asks the service (FISH_POCKET_API_URL, from .env.local, or the first argument)
# for each edition's list, as that edition would.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/local-env.sh
local_env_load "$PWD" >/dev/null
base="${1:-${FISH_POCKET_API_URL:-}}"
if [ -z "$base" ]; then
  echo "No service: set FISH_POCKET_API_URL in .env.local, or pass its address." >&2
  exit 1
fi
for pair in cn:com.wsw.dsh-ios global:com.wsw.fishpocket.global; do
  edition="${pair%%:*}"; bundle="${pair#*:}"
  out="app/DshIOS/Connectors/connectors-$edition.json"
  curl -fsS --max-time 20 -H "x-client-bundle: $bundle" "${base%/}/v1/connectors" \
    | python3 -I -c 'import json, sys; print(json.dumps(json.load(sys.stdin), ensure_ascii=False, indent=2))' > "$out.tmp"
  mv "$out.tmp" "$out"
  echo "$out: $(grep -c '"category"' "$out") connectors"
done
