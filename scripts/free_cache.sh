#!/bin/bash
# Ask ComfyUI to unload models and free GPU memory (POST /free).
#
# The JSON body is written to a file and sent with --data-binary @file.
# Inlining the JSON in a command that travels through nested SSH sessions
# breaks on quote escaping (observed 2026-11-19: HTTP 500); the file route
# survives. Keep it this way.
#
# Usage: ./free_cache.sh [api_base]   (default http://127.0.0.1:8188)
set -eu
API_BASE="${1:-${COMFY_API_BASE:-http://127.0.0.1:8188}}"
BODY_FILE="$(mktemp)"
trap 'rm -f "$BODY_FILE"' EXIT
printf '{"unload_models":true,"free_memory":true}' > "$BODY_FILE"
curl -sS -X POST "$API_BASE/free" \
  -H 'Content-Type: application/json' \
  --data-binary @"$BODY_FILE"
echo
echo "free requested from $API_BASE"
