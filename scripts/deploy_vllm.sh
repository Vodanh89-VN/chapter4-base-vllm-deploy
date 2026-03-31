#!/usr/bin/env bash
set -euo pipefail #Nó bật safe mode cho bash báo lỗi 

#Đọc file .env 
#load_env_file() = đọc file .env → export biến môi trường cho script sử dụng
load_env_file() {
  #local: Biến chỉ tồn tại trong function này, không ảnh hưởng bên ngoài.
  local env_file="$1" #Tham số thứ nhất truyền vào function  load_env_file .env -> .env
  local line="" #dòng hiện tại đang đọc
  local key="" # phần bên trái của =
  local value="" # phần bên phải của =
  local first_char="" #ký tự đầu của value
  local last_char="" # ký tự cuối của value

  while IFS= read -r line || [[ -n "$line" ]]; do # đọc từng dòng trong file
    line="${line%$'\r'}"
    [[ -z "$line" ]] && continue #bỏ dòng trống
    [[ "$line" =~ ^[[:space:]]*# ]] && continue #bỏ comment
    [[ "$line" != *=* ]] && continue  #chỉ nhận dòng có dấu =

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

#lấy thư mục root của project
'''
project/
   scripts/
       deploy_vllm.sh

=> ROOT_DIR = project/
'''
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" 
cd "$ROOT_DIR" # cd "$ROOT_DIR"

#Tạo env nếu chưa có
if [[ ! -f .env ]]; then 
  cp .env.example .env
  echo "Created .env from .env.example. Update values if needed."
fi

load_env_file .env # Đọc file

MODEL_REF="${1:-${MODEL_PATH:-${MODEL_NAME:-}}}" #MODEL_REF=/srv/models/qwen là đường dẫn đến model
if [[ -z "$MODEL_REF" ]]; then #kiểm tra path local
  echo "MODEL_PATH is empty. Set it in .env or pass local checkpoint path as first arg."
  exit 1
fi

if [[ ! -d "$MODEL_REF" && "$MODEL_REF" != /* && "$MODEL_REF" != ./* && "$MODEL_REF" != ../* ]]; then
  echo "This base repo only supports local checkpoint path."
  echo "Received: $MODEL_REF"
  echo "Example: bash scripts/deploy_vllm.sh /srv/models/my-llm-checkpoint"
  exit 1
fi

MODEL_DIR="$(realpath "$MODEL_REF")"
if [[ ! -d "$MODEL_DIR" ]]; then
  echo "Local model path not found: $MODEL_DIR"
  exit 1
fi

# là function dùng để kiểm tra xem thư mục model (checkpoint) có đầy đủ file cần thiết để chạy vLLM hay không trước khi deploy.
'''
config.json
tokenizer
weights 
'''
validate_checkpoint() {
  local dir="$1"
  local missing=()

  [[ -f "$dir/config.json" ]] || missing+=("config.json")
  [[ -f "$dir/tokenizer_config.json" ]] || missing+=("tokenizer_config.json")

  if ! find "$dir" -maxdepth 1 -type f \( -name "tokenizer.json" -o -name "tokenizer.model" -o -name "vocab.json" \) | grep -q .; then
    missing+=("tokenizer artifact (tokenizer.json|tokenizer.model|vocab.json)")
  fi

  if ! find "$dir" -maxdepth 1 -type f \( -name "*.safetensors" -o -name "*.bin" -o -name "model.safetensors.index.json" -o -name "pytorch_model.bin.index.json" \) | grep -q .; then
    missing+=("model weights (*.safetensors|*.bin)")
  fi

  if [[ "${#missing[@]}" -gt 0 ]]; then
    echo "Checkpoint is incomplete. Missing required artifacts:"
    for item in "${missing[@]}"; do
      echo " - $item"
    done
    return 1
  fi

  return 0
}

validate_checkpoint "$MODEL_DIR"

echo "[1/6] Runtime pre-check"
if command -v nvidia-smi >/dev/null 2>&1; then #GPU pre-check
  nvidia-smi --query-gpu=name,memory.total,memory.free,utilization.gpu --format=csv,noheader
else
  echo "nvidia-smi not found. Continue anyway."
fi

echo "[2/6] Build vLLM image"
docker build -t "${VLLM_IMAGE_NAME}" . #build Docker image

echo "[3/6] Restart container"
docker rm -f "${VLLM_CONTAINER_NAME}" >/dev/null 2>&1 || true #restart container

#build VLLM_ARGS
VLLM_ARGS=(
  --model /models/current
  --host 0.0.0.0
  --port 8000
  --dtype "${MODEL_DTYPE}"
  --max-model-len "${MAX_MODEL_LEN}"
  --gpu-memory-utilization "${GPU_MEMORY_UTILIZATION}"
)

if [[ "${CPU_OFFLOAD_GB}" != "0" ]]; then
  VLLM_ARGS+=(--cpu-offload-gb "${CPU_OFFLOAD_GB}")
fi

if [[ "${GENERATION_CONFIG_MODE}" == "vllm" ]]; then
  VLLM_ARGS+=(--generation-config vllm)
fi

if [[ -n "${EXTRA_VLLM_ARGS}" ]]; then
  # shellcheck disable=SC2206
  EXTRA_ARGS=( ${EXTRA_VLLM_ARGS} )
  VLLM_ARGS+=("${EXTRA_ARGS[@]}")
fi

docker run -d \
  --name "${VLLM_CONTAINER_NAME}" \
  --gpus all \
  -p "${VLLM_PORT}:8000" \
  -v "$MODEL_DIR:/models/current:ro" \
  "${VLLM_IMAGE_NAME}" \
  "${VLLM_ARGS[@]}"

echo "[4/6] Wait for readiness" # Chờ sẵn sàng .
TIMEOUT="${VLLM_STARTUP_TIMEOUT}"
POLL="${VLLM_STARTUP_POLL_INTERVAL}"
START_TS="$(date +%s)"

until curl -fsS "${VLLM_HEALTH_URL}" >/dev/null 2>&1; do #Vòng lặp chờ service sẵn sàng
  NOW_TS="$(date +%s)"
  ELAPSED="$((NOW_TS - START_TS))"
  if [[ "$ELAPSED" -ge "$TIMEOUT" ]]; then
    echo "vLLM did not become ready within ${TIMEOUT}s"
    echo "Container logs (last 120 lines):"
    docker logs --tail 120 "${VLLM_CONTAINER_NAME}" || true
    exit 1
  fi
  echo "... waiting (${ELAPSED}s/${TIMEOUT}s)"
  sleep "$POLL"
done

echo "[5/6] Health check passed" # khi server ready
curl -fsS "${VLLM_HEALTH_URL}" | sed -e 's/^/health: /' #In kết quả health check
echo "[6/6] Deploy summary"
echo "Model path      : ${MODEL_DIR}"
echo "Mounted path    : ${MODEL_DIR}"
echo "vLLM URL        : ${VLLM_BASE_URL}"
echo "Health URL      : ${VLLM_HEALTH_URL}"