#!/usr/bin/env bash
# Download collection snapshot(s) from a Qdrant cluster and upload them to S3 as-is (.snapshot files).
# Run this on a machine/pod that has network access to QDRANT_URL and has the
# AWS CLI configured (env vars, profile, or an attached IAM role).
#
# Usage:
#   ./export_to_s3.sh -c collection_name[:snapshot_name] [-c another ...]
#   ./export_to_s3.sh -a                       # snapshot + export ALL collections
#   ./export_to_s3.sh -c my_collection --create   # take a fresh snapshot before exporting
#
# If ":snapshot_name" is omitted, the most recently created existing snapshot
# for that collection is used (one is NOT created automatically unless --create is passed).
#
# Required env vars:
#   QDRANT_URL, QDRANT_API_KEY   source cluster
#   S3_BUCKET                    destination bucket
# Optional env vars:
#   S3_PREFIX                    key prefix (default: qdrant-snapshots)
#   WORK_DIR                     local scratch dir for downloads (default: mktemp -d)
#
# Writes a manifest.json to WORK_DIR (and prints its path) mapping each
# collection to its uploaded s3:// URI, for use by restore_from_s3.sh --manifest.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source ./common.sh

require_cmd curl jq aws
require_env QDRANT_URL QDRANT_API_KEY S3_BUCKET

S3_PREFIX="${S3_PREFIX:-qdrant-snapshots}"
WORK_DIR="${WORK_DIR:-$(mktemp -d)}"
mkdir -p "$WORK_DIR"

ALL=0
CREATE=0
ITEMS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -a) ALL=1; shift ;;
    -c) ITEMS+=("$2"); shift 2 ;;
    --create) CREATE=1; shift ;;
    -h|--help) echo "usage: $0 [-a] [-c collection[:snapshot]] [--create]"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

if [ "$ALL" -eq 1 ]; then
  mapfile -t names < <(qdrant_curl "$QDRANT_URL" "$QDRANT_API_KEY" "$QDRANT_URL/collections" | jq -r '.result.collections[].name')
  ITEMS=()
  for n in "${names[@]}"; do ITEMS+=("$n"); done
fi

if [ "${#ITEMS[@]}" -eq 0 ]; then
  echo "error: no collections specified; pass -c NAME[:snapshot] (repeatable) or -a" >&2
  exit 1
fi

manifest="$WORK_DIR/manifest.json"
echo "{}" > "$manifest"

for item in "${ITEMS[@]}"; do
  collection="${item%%:*}"
  snapshot="${item#*:}"
  [ "$snapshot" = "$item" ] && snapshot=""   # no ":" present

  if [ "$CREATE" -eq 1 ]; then
    log "creating fresh snapshot for '$collection'"
    resp=$(qdrant_curl "$QDRANT_URL" "$QDRANT_API_KEY" -X POST "$QDRANT_URL/collections/$collection/snapshots?wait=true")
    snapshot=$(echo "$resp" | jq -r '.result.name')
  elif [ -z "$snapshot" ]; then
    log "looking up most recent existing snapshot for '$collection'"
    snapshot=$(qdrant_curl "$QDRANT_URL" "$QDRANT_API_KEY" "$QDRANT_URL/collections/$collection/snapshots" \
      | jq -r '.result | sort_by(.creation_time) | last | .name')
    if [ -z "$snapshot" ] || [ "$snapshot" = "null" ]; then
      echo "error: no existing snapshot found for '$collection'; pass --create or -c $collection:<name>" >&2
      exit 1
    fi
  fi

  local_file="$WORK_DIR/${collection}__${snapshot}"
  log "downloading snapshot '$snapshot' for '$collection' -> $local_file"
  curl -sS -f -H "api-key: $QDRANT_API_KEY" \
    "$QDRANT_URL/collections/$collection/snapshots/$snapshot" \
    -o "$local_file"

  s3_uri="s3://$S3_BUCKET/$S3_PREFIX/$collection/$snapshot"
  log "uploading to $s3_uri"
  aws s3 cp "$local_file" "$s3_uri"

  tmp_manifest="$WORK_DIR/manifest.json.tmp"
  jq --arg c "$collection" --arg u "$s3_uri" '.[$c] = $u' "$manifest" > "$tmp_manifest"
  mv "$tmp_manifest" "$manifest"

  rm -f "$local_file"
done

log "manifest written to $manifest"
cat "$manifest"
