#!/usr/bin/env bash
# Restore collection snapshot(s) from S3 into a (new) Qdrant cluster.
#
# Generates a short-lived presigned S3 URL and hands it to Qdrant's
# "recover from URL" API, so the target cluster pulls the snapshot directly
# from S3 instead of routing the data through this machine. The target
# collection is created/recreated by Qdrant from the snapshot; it does not
# need to exist beforehand.
#
# Usage:
#   ./restore_from_s3.sh -c collection_name -u s3://bucket/prefix/collection/snapshot_name
#   ./restore_from_s3.sh --manifest /path/to/manifest.json   # from export_to_s3.sh
#
# Required env vars:
#   TARGET_QDRANT_URL, TARGET_QDRANT_API_KEY   destination cluster
# Optional:
#   PRESIGN_EXPIRY   seconds the presigned URL stays valid (default 3600)

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source ./common.sh

require_cmd curl jq aws
require_env TARGET_QDRANT_URL TARGET_QDRANT_API_KEY

PRESIGN_EXPIRY="${PRESIGN_EXPIRY:-3600}"
MANIFEST=""
declare -A PAIRS=()

while [ $# -gt 0 ]; do
  case "$1" in
    -c) COLLECTION="$2"; shift 2 ;;
    -u) S3_URI="$2"; shift 2 ;;
    --manifest) MANIFEST="$2"; shift 2 ;;
    -h|--help) echo "usage: $0 -c collection -u s3://bucket/key | --manifest manifest.json"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

restore_one() {
  local collection="$1" s3_uri="$2"
  log "presigning $s3_uri (expires in ${PRESIGN_EXPIRY}s)"
  local url
  url=$(aws s3 presign "$s3_uri" --expires-in "$PRESIGN_EXPIRY")

  log "requesting recovery of '$collection' on $TARGET_QDRANT_URL from presigned URL"
  qdrant_curl "$TARGET_QDRANT_URL" "$TARGET_QDRANT_API_KEY" \
    -X PUT "$TARGET_QDRANT_URL/collections/$collection/snapshots/recover" \
    -d "{\"location\": \"$url\"}" >/dev/null
  log "recovery request for '$collection' accepted"
}

if [ -n "$MANIFEST" ]; then
  require_cmd jq
  while IFS=$'\t' read -r collection s3_uri; do
    restore_one "$collection" "$s3_uri"
  done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' "$MANIFEST")
else
  : "${COLLECTION:?error: pass -c collection or --manifest manifest.json}"
  : "${S3_URI:?error: pass -u s3://bucket/key or --manifest manifest.json}"
  restore_one "$COLLECTION" "$S3_URI"
fi
