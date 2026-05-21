#!/usr/bin/env bash
set -euo pipefail

API_PATH="${1:?usage: $0 <compute-api-path>}"

TOKEN="$(curl -s -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token \
  | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"

curl -sS \
  -H "Authorization: Bearer ${TOKEN}" \
  "https://compute.googleapis.com/compute/v1/${API_PATH}"
