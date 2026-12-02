#!/bin/bash
# First-boot script for the NovaBank lab box (Ubuntu 24.04, ARM64).
# Installs Docker + the Compose plugin and creates the app's secrets ON the instance,
# so they never pass through Terraform, GitHub or anyone's laptop.
# The app itself is deployed by the CI/CD pipeline (deploy/deploy.sh via SSM).
# Log: /var/log/novabank-bootstrap.log   Done marker: /var/lib/novabank-bootstrap.done
set -euo pipefail
exec > >(tee -a /var/log/novabank-bootstrap.log) 2>&1

export DEBIAN_FRONTEND=noninteractive
# Ubuntu mirrors are sometimes briefly out of sync: retry instead of failing the whole boot.
for i in 1 2 3 4 5; do apt-get update -q && break; echo "apt update failed, retry $i"; sleep 10; done
apt-get install -y -q docker.io docker-compose-v2 docker-buildx
systemctl enable --now docker

install -d -m 750 /opt/novabank
cd /opt/novabank
umask 077
if [ ! -f backend.env ]; then
  # No "set -x" in this script: these values must never reach the log.
  db_password=$(openssl rand -hex 24)
  jwt_secret=$(openssl rand -hex 32)
  printf 'POSTGRES_PASSWORD=%s\n' "$db_password" > db.env
  printf 'DATABASE_URL=postgresql+psycopg://novabank:%s@db:5432/novabank\nJWT_SECRET=%s\n' \
    "$db_password" "$jwt_secret" > backend.env
  echo "secrets created in /opt/novabank (db.env, backend.env, mode 600)"
fi

docker --version
docker compose version
touch /var/lib/novabank-bootstrap.done
