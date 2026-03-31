# Dùng image chính thức của vLLM làm nền tảng
FROM vllm/vllm-openai:latest 

#set thư mục làm việc mặc định
WORKDIR /app

# copy file từ host → container
COPY config/model_config.yaml /app/config/model_config.yaml

EXPOSE 8000

#khi container start → chạy vLLM API server OpenAI-compatible API server
ENTRYPOINT ["python3", "-m", "vllm.entrypoints.openai.api_server"] 
# đới số mặc định
CMD ["--host", "0.0.0.0", "--port", "8000"]