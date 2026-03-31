# Chapter 4 Base vLLM Deploy (Chỉ dùng Local Checkpoint)

Base repo này chỉ làm một việc: self-host một model LLM bằng vLLM từ checkpoint đã có sẵn trên server. Không FastAPI, không Gradio, không tự tải model.

## 1) Phạm vi

- Input: thư mục checkpoint local trên server.
- Output: endpoint OpenAI-compatible tại localhost.
- Mỗi container chỉ chạy một instance của một model.

## 2) Cấu trúc repo

```text
chapter4-base-vllm-deploy/
  Dockerfile
  .env.example
  config/
    model_config.yaml
  scripts/
    deploy_vllm.sh
    cleanup_vllm.sh
    stop_vllm.sh
    logs_vllm.sh
```

## 3) Các bước deploy

### Bước 1 - Chuẩn bị host

Cần có:

- Docker
- NVIDIA driver + NVIDIA Container Toolkit
- GPU có VRAM đủ cho model

```bash
cd chapter4-base-vllm-deploy
cp .env.example .env
```

### Bước 2 - Cấu hình .env

Bắt buộc:

```bash
MODEL_PATH=/srv/models/my-llm-checkpoint
```

Các biến memory/runtime quan trọng:

```bash
MODEL_DTYPE=float16
MAX_MODEL_LEN=2048
GPU_MEMORY_UTILIZATION=0.95
CPU_OFFLOAD_GB=10
VLLM_STARTUP_TIMEOUT=600
```

### Bước 3 - Deploy

```bash
# Cách 1: dùng MODEL_PATH trong .env
bash scripts/deploy_vllm.sh

# Cách 2: override path trực tiếp
bash scripts/deploy_vllm.sh /srv/models/my-llm-checkpoint
```

Script sẽ:

1. Kiểm tra GPU runtime
2. Validate bộ file checkpoint
3. Build docker image
4. Start container và mount checkpoint read-only vào /models/current
5. Chờ đến khi /health trả về 200

### Bước 4 - Theo dõi và quản lý

```bash
bash scripts/logs_vllm.sh
bash scripts/stop_vllm.sh
```

Cleanup để rebuild:

```bash
bash scripts/cleanup_vllm.sh --remove-image
```

Cleanup remote qua SSH:

```bash
bash scripts/cleanup_vllm.sh --ssh ubuntu@10.0.0.12 --container my-vllm --image my-vllm --remove-image
```

## 4) Yêu cầu checkpoint (rất quan trọng)

Để host được, thư mục checkpoint phải có tối thiểu:

- config.json
- tokenizer_config.json
- ít nhất 1 tokenizer artifact:
  - tokenizer.json, hoặc
  - tokenizer.model, hoặc
  - vocab.json
- ít nhất 1 weight artifact:
  - *.safetensors, hoặc
  - *.bin, hoặc
  - index file của sharded weights

Nếu thiếu, deploy script sẽ fail sớm để tránh container khởi động lỗi nửa chừng.

## 5) vLLM hỗ trợ model như thế nào

vLLM phù hợp nhất với model theo định dạng Hugging Face Transformers checkpoint cho các kiến trúc decoder/causal LM phổ biến.

Thường deploy được:

- Llama family
- Qwen family
- Mistral / Mixtral
- DeepSeek Coder family

Cần cảnh báo:

- Không phải mọi model trên Hugging Face đều được vLLM hỗ trợ.
- Nếu architecture không nằm trong danh sách vLLM support, container sẽ khởi động thất bại.

Các trường hợp thường không deploy trực tiếp được:

- GGUF/GGML hoặc format dành cho llama.cpp
- checkpoint không đầy đủ artifact
- chỉ có LoRA adapter mà không có base model weights
- format từ engine khác, không theo Transformers checkpoint convention

Khuyến nghị: xác nhận model architecture support trong tài liệu chính thức của vLLM trước khi deploy production.

## 6) Các yếu tố ảnh hưởng đến vLLM

### 6.1 MAX_MODEL_LEN

MAX_MODEL_LEN tăng sẽ làm KV cache tăng mạnh, dễ gây OOM hơn. Nếu bị OOM, giảm MAX_MODEL_LEN là cách nhanh nhất.

### 6.2 GPU_MEMORY_UTILIZATION

Đặt quá cao dễ gây startup fail. Đặt quá thấp thì lãng phí VRAM. Thường bắt đầu từ 0.9 -> 0.95 rồi tinh chỉnh.

### 6.3 CPU_OFFLOAD_GB

Giúp khởi động model lớn trên GPU nhỏ, nhưng throughput sẽ giảm do phải stream giữa GPU và RAM.

### 6.4 Startup timeout

Model lớn có thể cần vài phút để warm up. Nếu timeout ngắn, script sẽ kết luận sai là deploy fail.

### 6.5 1 container = 1 model instance

Base này mount 1 model vào /models/current, nên mỗi container chỉ phục vụ 1 model.

Nếu cần multi-model:

- chạy nhiều container
- mỗi container 1 MODEL_PATH
- map port khác nhau (8001, 8002, ...)

## 7) Quick API sanity check

Sau khi ready:

```bash
curl http://localhost:8000/health
```

OpenAI-compatible base URL:

```bash
http://localhost:8000/v1
```