#!/usr/bin/env bash
# Create a snapshot for one, several, or all collections on a Qdrant cluster.
#
# Usage:
#   ./generate_snapshot.sh -c collection_name [-c another_collection ...]
#   ./generate_snapshot.sh -a          # all collections
#
# Required env vars:
#   QDRANT_URL       e.g. https://xxxx.your-hybrid-cloud.qdrant.io:6333
#   QDRANT_API_KEY   API key for QDRANT_URL
#
# Prints one line per collection: "<collection> <snapshot_name>"
# so it can be piped straight into export_to_s3.sh.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source ./common.sh

require_cmd curl jq
require_env QDRANT_URL QDRANT_API_KEY

ALL=0
COLLECTIONS=()
while getopts "ac:h" opt; do
  case "$opt" in
    a) ALL=1 ;;
    c) COLLECTIONS+=("$OPTARG") ;;
    h) echo "usage: $0 [-a] [-c collection ...]"; exit 0 ;;
    *) exit 1 ;;
  esac
done

if [ "$ALL" -eq 1 ]; then
  log "listing all collections on $QDRANT_URL"
  mapfile -t COLLECTIONS < <(qdrant_curl "$QDRANT_URL" "$QDRANT_API_KEY" "$QDRANT_URL/collections" | jq -r '.result.collections[].name')
fi

if [ "${#COLLECTIONS[@]}" -eq 0 ]; then
  echo "error: no collections specified; pass -c NAME (repeatable) or -a for all" >&2
  exit 1
fi

for collection in "${COLLECTIONS[@]}"; do
  log "creating snapshot for collection '$collection'"
  resp=$(qdrant_curl "$QDRANT_URL" "$QDRANT_API_KEY" -X POST "$QDRANT_URL/collections/$collection/snapshots?wait=true")
  name=$(echo "$resp" | jq -r '.result.name')
  size=$(echo "$resp" | jq -r '.result.size // "unknown"')
  log "snapshot '$name' created for '$collection' (size: $size bytes)"
  echo "$collection $name"
done
