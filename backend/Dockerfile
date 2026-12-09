# API image. Build context: backend/
FROM python:3.11-slim

ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
WORKDIR /app

COPY requirements.txt .
RUN pip install -r requirements.txt

COPY alembic.ini .
COPY alembic ./alembic
COPY app ./app
COPY scripts ./scripts

# Fitted ML models and uploaded dish photos live here; compose mounts volumes on them.
RUN useradd --create-home appuser && mkdir -p media ml_artifacts && chown -R appuser /app
USER appuser

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s \
  CMD python -c "import urllib.request as u; u.urlopen('http://localhost:8000/health')"

# Migrations run first, so the schema always matches the code. ONE worker on purpose: live updates
# (WebSocket) are kept in this process's memory, so a second worker would miss half the events.
CMD ["sh", "-c", "alembic upgrade head && uvicorn app.main:app --host 0.0.0.0 --port 8000 --workers 1"]
