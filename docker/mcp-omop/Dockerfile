FROM python:3.11-slim

WORKDIR /app

RUN pip install --no-cache-dir mcp sqlalchemy psycopg2-binary uvicorn starlette httpx

COPY server.py /app/server.py

EXPOSE 8080

CMD ["python3", "server.py"]
