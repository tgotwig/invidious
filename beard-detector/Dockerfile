# The detector needs no internet, so it's best to run it in an internal network
FROM python:3.14-slim
RUN pip install --no-cache-dir --only-binary :all: numpy==2.6.0 onnxruntime==1.32.0 pillow==13.0.0
ENV ORT_DISABLE_TELEMETRY=1
WORKDIR /app

# YuNet (MIT) finds the faces
ADD --chmod=444 --checksum=sha256:8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4 \
    https://huggingface.co/opencv/face_detection_yunet/resolve/3cc26e7f1014a5ee5d74a42acee58bafc9d0a310/face_detection_yunet_2023mar.onnx faces.onnx
# CLIP ViT-B/32 (MIT) describes them
ADD --chmod=444 --checksum=sha256:583fd1110a514667812fee7d684952aaf82a99b959760c8d7dca7e0ab9839299 \
    https://huggingface.co/Xenova/clip-vit-base-patch32/resolve/6b7c523703ae26e39be4b03774966f8571c7f523/onnx/vision_model_quantized.onnx clip.onnx
COPY --chmod=444 beard.json detector.py ./

USER nobody
EXPOSE 8000
HEALTHCHECK --interval=60s --timeout=5s --start-period=30s --start-interval=1s \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000', timeout=3)"]
CMD ["python", "detector.py"]
