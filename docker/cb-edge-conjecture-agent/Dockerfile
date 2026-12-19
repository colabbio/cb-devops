FROM python:3.12-slim

WORKDIR /app
COPY agent.py /app/agent.py

EXPOSE 8090
ENV PORT=8090 HOSPITAL_ID=hospital-a MEDVFS_DATA_DIR=/mnt/medvfs MIN_COHORT_K=5
USER nobody
CMD ["python3", "/app/agent.py"]
