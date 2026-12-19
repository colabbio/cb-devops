FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt
COPY agent.py /app/agent.py
COPY fastapi_app.py /app/fastapi_app.py

EXPOSE 8090
ENV PORT=8090 HOSPITAL_ID=hospital-a MEDVFS_DATA_DIR=/mnt/medvfs MIN_COHORT_K=5
USER nobody
CMD ["uvicorn", "fastapi_app:app", "--host", "0.0.0.0", "--port", "8090"]
