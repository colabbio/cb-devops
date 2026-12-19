FROM python:3.12-slim

WORKDIR /app
COPY server.py /app/server.py

EXPOSE 8095
ENV PORT=8095 EGRESS_ENABLED=false
USER nobody
CMD ["python3", "/app/server.py"]
