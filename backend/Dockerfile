# syntax=docker/dockerfile:1
# NovaBank API (FastAPI) - production image
#
# Stage 1 "build": install the Python libraries into a virtual environment.
# Stage 2 "runtime": copy ONLY that environment + main.py and worker.py into a clean image.
# Tests, pytest/httpx, pip caches and build tools never reach the final image.

FROM python:3.12-slim AS build
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
# Copy the requirements first: this layer is cached until requirements.txt changes.
COPY requirements.txt .
RUN pip install -r requirements.txt


FROM python:3.12-slim AS runtime
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Dedicated non-root user with a fixed UID (easy to match in Kubernetes/ECS policies).
RUN groupadd --system --gid 10001 app \
 && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --from=build /opt/venv /opt/venv
WORKDIR /app
# Code is owned by root and only readable by "app": the process cannot modify itself.
COPY main.py worker.py .

USER 10001:10001
EXPOSE 8000

# Healthy = app is up AND can reach the database (same check Nginx/ALB/Compose would use).
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD ["python", "-c", "import sys,urllib.request; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health/ready', timeout=2).status == 200 else 1)"]

# DATABASE_URL and JWT_SECRET are NOT baked in: they are supplied at run time.
# --forwarded-allow-ips '*' is safe only because the API port is never published;
# the only client is the Nginx container in front of it.
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--forwarded-allow-ips", "*"]
