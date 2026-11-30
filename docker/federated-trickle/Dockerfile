FROM python:3.11-slim

LABEL org.opencontainers.image.title="ColabBio Trickle-Down & Federated Learning Agent" \
      org.opencontainers.image.description="Persistent ONNX->Triton Trickle-Down Daemon & Ephemeral Federated Learning Round Sidecar (CB-PLAN-FED-DIST-001)" \
      org.opencontainers.image.vendor="ColabBio" \
      org.opencontainers.image.licenses="LicenseRef-ColabBio-Enterprise"

RUN groupadd -g 10001 colabbio && \
    useradd -u 10001 -g colabbio -m -s /usr/sbin/nologin colabbio && \
    mkdir -p /app /mnt/data/triton_models /dev/shm/federated-exchange && \
    chown -R colabbio:colabbio /app /mnt/data/triton_models /dev/shm/federated-exchange

WORKDIR /app
COPY trickle_down_daemon.py federated_round_sidecar.py /app/
RUN chmod +x /app/trickle_down_daemon.py /app/federated_round_sidecar.py

USER 10001:10001
ENV PYTHONUNBUFFERED=1 \
    TRITON_MODEL_REPO=/mnt/data/triton_models

ENTRYPOINT ["python3", "/app/trickle_down_daemon.py"]
