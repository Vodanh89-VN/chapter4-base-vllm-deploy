#!/usr/bin/env bash
set -euo pipefail

load_env_file() {
  
  local env_file="$1" 
  local line="" 
  local key="" 
  local value="" 
  local first_char="" 
  local last_char="" 

  while IFS= read -r line || [[ -n "$line" ]]; do 
    line="${line%$'\r'}"
    [[ -z "$line" ]] && continue 
    [[ "$line" =~ ^[[:space:]]*# ]] && continue 
    [[ "$line" != *=* ]] && continue

    key="${line%%=*}"
    value="${line#*=}"

    key="${key#export }"
    key="${key#${key%%[![:space:]]*}}"
    key="${key%${key##*[![:space:]]}}"
    value="${value#${value%%[![:space:]]*}}"

    first_char="${value:0:1}"
    last_char="${value: -1}"
    if [[ "$first_char" == '"' && "$last_char" == '"' ]]; then
      value="${value:1:${#value}-2}"
    elif [[ "$first_char" == "'" && "$last_char" == "'" ]]; then
      value="${value:1:${#value}-2}"
    fi

    export "$key=$value"
  done < "$env_file"
}

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" #lấy thư mục root của project
cd "$ROOT_DIR"

if [[ -f .env ]]; then #tạo .env nếu chưa có
  load_env_file .env
fi

SSH_TARGET=""
CONTAINER_NAME="${VLLM_CONTAINER_NAME:-chapter4-base-vllm}"
IMAGE_NAME="${VLLM_IMAGE_NAME:-chapter4-base-vllm}"
REMOVE_IMAGE=0
PRUNE_DANGLING=0
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ssh)
      SSH_TARGET="$2"
      shift 2
      ;;
    --container)
      CONTAINER_NAME="$2"
      shift 2
      ;;
    --image)
      IMAGE_NAME="$2"
      shift 2
      ;;
    --remove-image)
      REMOVE_IMAGE=1
      shift
      ;;
    --prune-dangling)
      PRUNE_DANGLING=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      cat <<'USAGE'
Usage:
  bash scripts/cleanup_vllm.sh [options]

Options:
  --ssh <user@host>      Run cleanup on remote server via SSH
  --container <name>     Docker container name (default from .env VLLM_CONTAINER_NAME)
  --image <name>         Docker image name (default from .env VLLM_IMAGE_NAME)
  --remove-image         Also remove docker image
  --prune-dangling       Also run docker image prune -f
  --dry-run              Print commands only
  -h, --help             Show this help

Examples:
  bash scripts/cleanup_vllm.sh
  bash scripts/cleanup_vllm.sh --remove-image
  bash scripts/cleanup_vllm.sh --container chapter4-base-vllm --image chapter4-base-vllm --remove-image
  bash scripts/cleanup_vllm.sh --ssh ubuntu@10.0.0.12 --container my-vllm --image my-vllm --remove-image
USAGE
      exit 0
      ;;
    *)
      echo "Unknown argument: $1"
      exit 1
      ;;
  esac
done

run_cmd() {
  local cmd="$1"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ -n "$SSH_TARGET" ]]; then
      echo "[dry-run][ssh:$SSH_TARGET] $cmd"
    else
      echo "[dry-run][local] $cmd"
    fi
    return 0
  fi

  if [[ -n "$SSH_TARGET" ]]; then
    ssh "$SSH_TARGET" "bash -lc $(printf '%q' "$cmd")"
  else
    bash -lc "$cmd"
  fi
}

echo "Cleanup target: ${SSH_TARGET:-local-machine}"
echo "Container: $CONTAINER_NAME"
echo "Image    : $IMAGE_NAME"

run_cmd "docker rm -f $(printf '%q' "$CONTAINER_NAME") >/dev/null 2>&1 || true"
echo "Container removed (if existed): $CONTAINER_NAME"

if [[ "$REMOVE_IMAGE" -eq 1 ]]; then
  run_cmd "docker rmi $(printf '%q' "$IMAGE_NAME") >/dev/null 2>&1 || true"
  echo "Image removed (if existed): $IMAGE_NAME"
fi

if [[ "$PRUNE_DANGLING" -eq 1 ]]; then
  run_cmd "docker image prune -f >/dev/null 2>&1 || true"
  echo "Dangling docker images pruned"
fi

echo "Cleanup done"