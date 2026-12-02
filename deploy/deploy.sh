#!/bin/bash
# Release NovaBank on the server. Run by the CI/CD pipeline through SSM Run Command (as root).
# Usage: deploy.sh <owner/repo> <git-sha> <dockerhub-username>
#
# 1. fetch compose.yaml from GitHub at exactly this commit
# 2. point .env at the images built from this commit
# 3. pull + start, wait until every container is healthy
# 4. smoke test; if it fails, roll back to the previous release
set -euo pipefail

REPO="$1"; SHA="$2"; HUB_USER="$3"
DIR=/opt/novabank
cd "$DIR"

[ -f /var/lib/novabank-bootstrap.done ] || { echo "first-boot setup not finished yet"; exit 1; }

echo "== release $SHA =="
curl -fsSL "https://raw.githubusercontent.com/${REPO}/${SHA}/deploy/compose.yaml" -o compose.yaml.new
mv compose.yaml.new compose.yaml

[ -f .env ] && cp .env .env.previous
printf 'DOCKERHUB_USERNAME=%s\nIMAGE_TAG=%s\n' "$HUB_USER" "$SHA" > .env

rollback() {
  echo "!! release failed"
  docker compose logs --tail 50 || true
  if [ -f .env.previous ]; then
    echo "!! rolling back to: $(grep IMAGE_TAG .env.previous)"
    cp .env.previous .env
    docker compose up -d --wait --wait-timeout 120 || true
  fi
  exit 1
}
trap rollback ERR

docker compose pull --quiet
docker compose up -d --remove-orphans --wait --wait-timeout 180
docker compose ps

echo "== smoke test =="
curl -fsS -o /dev/null http://127.0.0.1/   # on its own line so a failure triggers the rollback
echo "web page: OK"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1/api/login \
  -H 'Content-Type: application/json' -d '{"username":"nobody_here","password":"not-a-real-password"}')
echo "API login with wrong password -> $code (expected 401)"
[ "$code" = 401 ]

trap - ERR
docker image prune -f >/dev/null
echo "== deployed $SHA =="
