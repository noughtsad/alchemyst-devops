#!/usr/bin/env bash
set -euo pipefail

PROJECT_ID="${1:?usage: $0 <project-id> <zone> <instance-name> [port] }"
ZONE="${2:?usage: $0 <project-id> <zone> <instance-name> [port] }"
INSTANCE_NAME="${3:?usage: $0 <project-id> <zone> <instance-name> [port] }"
PORT="${4:-1}"

TOKEN="$(curl -s -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token \
  | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"

curl -sS \
  -H "Authorization: Bearer ${TOKEN}" \
  "https://compute.googleapis.com/compute/v1/projects/${PROJECT_ID}/zones/${ZONE}/instances/${INSTANCE_NAME}/serialPort?port=${PORT}"
