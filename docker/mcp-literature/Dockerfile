FROM python:3.12-slim

WORKDIR /app
COPY requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r /app/requirements.txt
COPY server.py /app/server.py
COPY fastmcp_server.py /app/fastmcp_server.py

EXPOSE 8095
ENV PORT=8095 EGRESS_ENABLED=false
USER nobody
CMD ["python3", "/app/server.py"]
