#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -f .env ]]; then
  # shellcheck disable=SC1091
  source .env
fi

CONTAINER_NAME="${VLLM_CONTAINER_NAME:-chapter4-base-vllm}"
docker logs -f "$CONTAINER_NAME"