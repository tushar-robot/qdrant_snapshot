#!/usr/bin/env bash
# Shared helpers sourced by the other scripts in this directory.

require_cmd() {
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || { echo "error: required command '$c' not found in PATH" >&2; exit 1; }
  done
}

require_env() {
  for v in "$@"; do
    if [ -z "${!v:-}" ]; then
      echo "error: environment variable $v is not set (see .env.example)" >&2
      exit 1
    fi
  done
}

# curl wrapper that adds the Qdrant api-key header (if set) and fails loudly on HTTP errors.
# Usage: qdrant_curl <base_url> <api_key> <curl args...>
qdrant_curl() {
  local base_url="$1" api_key="$2"; shift 2
  local args=(-sS -H "Content-Type: application/json")
  [ -n "$api_key" ] && args+=(-H "api-key: $api_key")
  local http_code
  local tmp
  tmp="$(mktemp)"
  http_code=$(curl "${args[@]}" -w '%{http_code}' -o "$tmp" "$@")
  if [ "$http_code" -lt 200 ] || [ "$http_code" -ge 300 ]; then
    echo "error: request to $base_url failed with HTTP $http_code" >&2
    cat "$tmp" >&2
    rm -f "$tmp"
    exit 1
  fi
  cat "$tmp"
  rm -f "$tmp"
}

log() { echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo now)] $*" >&2; }
