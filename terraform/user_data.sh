#!/bin/bash
# First-boot script (rendered by Terraform templatefile, so the values in the block below are filled in).
# Turns this Ubuntu 24.04 instance into a single-node Kubernetes cluster (k3s) with Argo CD, and
# connects the app to the private RDS PostgreSQL. Argo CD then keeps the cluster in sync with Git.
# Log: /var/log/novabank-bootstrap.log   Done marker: /var/lib/novabank-bootstrap.done
set -euo pipefail
exec > >(tee -a /var/log/novabank-bootstrap.log) 2>&1
# No "set -x" anywhere: secrets are created below and must never reach the log.
# Keep "dollar + curly brace" out of this file except for the Terraform values below: it is a template.

K3S_VERSION="v1.37.2+k3s1"
ARGOCD_VERSION="v3.6.4"
APP_MANIFEST="https://raw.githubusercontent.com/bhsabishek/banking-application/main/argocd/application.yaml"
DB_HOST="${db_host}"
DB_SECRET_ARN="${db_secret_arn}"
AWS_REGION="${region}"
RDS_CA_URL="https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem"
# Notifications (notifications.tf): queue, IRSA pod roles and the S3 bucket that publishes the cluster's login keys
OIDC_ISSUER="${oidc_issuer}"
OIDC_BUCKET="${oidc_bucket}"
QUEUE_URL="${queue_url}"
PUBLISHER_ROLE_ARN="${publisher_role_arn}"
WORKER_ROLE_ARN="${worker_role_arn}"
NOTIFY_EMAIL="${notify_email}"

export DEBIAN_FRONTEND=noninteractive
# Ubuntu mirrors are sometimes briefly out of sync: retry instead of failing the whole boot.
for i in 1 2 3 4 5; do apt-get update -q && break; echo "apt update failed, retry $i"; sleep 10; done
# postgresql-client: psql to create the app's DB user. python3-boto3: reads the RDS master secret and uploads the OIDC files.
apt-get install -y -q curl ca-certificates postgresql-client python3-boto3

# ---------- 1. k3s: lightweight, certified Kubernetes (includes Traefik ingress) ----------
# The two kube-apiserver flags make service-account tokens verifiable by AWS (IRSA): the token issuer is the
# S3 bucket URL, whose discovery document and public keys are uploaded in step 2.
# Lab shortcut: the official installer script is piped to sh. In production pin and verify the binary instead.
# The API server (6443) is NOT exposed: the security group only allows port 80, and kubectl runs on the node.
if ! command -v k3s >/dev/null 2>&1; then # skip when re-running this script on an existing node
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$K3S_VERSION" K3S_KUBECONFIG_MODE=600 sh -s - server --secrets-encryption \
    --kube-apiserver-arg="service-account-issuer=$OIDC_ISSUER" \
    --kube-apiserver-arg="service-account-jwks-uri=$OIDC_ISSUER/keys.json"
fi
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

for i in $(seq 1 60); do kubectl get nodes >/dev/null 2>&1 && break; sleep 5; done
kubectl wait --for=condition=Ready node --all --timeout=300s
# k3s creates CoreDNS a few seconds AFTER the node is Ready: wait for it to exist first
for i in $(seq 1 60); do kubectl -n kube-system get deployment coredns >/dev/null 2>&1 && break; sleep 5; done
kubectl -n kube-system rollout status deployment/coredns --timeout=300s

# ---------- 2. IRSA: publish the cluster's OpenID discovery document and PUBLIC signing keys ----------
# AWS STS downloads these two files to check the tokens of pods that ask for a role. The private key never leaves the node.
oidc_dir=$(mktemp -d)
for i in $(seq 1 30); do
  kubectl get --raw /.well-known/openid-configuration > "$oidc_dir/openid-configuration" \
    && kubectl get --raw /openid/v1/jwks > "$oidc_dir/keys.json" && break
  echo "waiting for the OIDC endpoints, retry $i"; sleep 5
done
upload_oidc() {
  OIDC_DIR="$oidc_dir" OIDC_BUCKET="$OIDC_BUCKET" AWS_REGION="$AWS_REGION" python3 -c '
import boto3, os
s3 = boto3.client("s3", region_name=os.environ["AWS_REGION"])
for src, key in (("openid-configuration", ".well-known/openid-configuration"), ("keys.json", "keys.json")):
    with open(os.path.join(os.environ["OIDC_DIR"], src), "rb") as f:
        s3.put_object(Bucket=os.environ["OIDC_BUCKET"], Key=key, Body=f.read(), ContentType="application/json")'
}
# Retry: a brand-new IAM permission can take a minute to become effective.
for i in $(seq 1 30); do upload_oidc && break; echo "waiting for S3 access, retry $i"; sleep 10; done
for i in $(seq 1 12); do curl -fsS "$OIDC_ISSUER/.well-known/openid-configuration" >/dev/null && break; sleep 5; done
curl -fsS "$OIDC_ISSUER/.well-known/openid-configuration" >/dev/null # stop here if the documents are not public
rm -rf "$oidc_dir"
echo "OIDC discovery documents published"

# ---------- 3. Database access: app user on RDS, credentials stored only in the cluster, never in Git ----------
kubectl create namespace novabank --dry-run=client -o yaml | kubectl apply -f -
# Notification settings for the pods (no secrets: ARNs, a queue URL and an email address). Not in Git.
kubectl -n novabank create configmap novabank-aws \
  --from-literal=AWS_REGION="$AWS_REGION" --from-literal=QUEUE_URL="$QUEUE_URL" \
  --from-literal=PUBLISHER_ROLE_ARN="$PUBLISHER_ROLE_ARN" --from-literal=WORKER_ROLE_ARN="$WORKER_ROLE_ARN" \
  --from-literal=NOTIFY_EMAIL="$NOTIFY_EMAIL" --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n novabank get secret novabank-backend >/dev/null 2>&1; then
  umask 077
  tmp=$(mktemp -d)

  # AWS's CA certificate lets the backend verify it is really talking to RDS (sslmode=verify-full)
  curl -fsSL "$RDS_CA_URL" -o "$tmp/global-bundle.pem"

  # RDS master password: AWS keeps it in Secrets Manager; this node's IAM role may read exactly that one secret.
  # Retry: a brand-new IAM permission can take a minute to become effective.
  get_master_password() {
    DB_SECRET_ARN="$DB_SECRET_ARN" AWS_REGION="$AWS_REGION" python3 -c '
import boto3, json, os
s = boto3.client("secretsmanager", region_name=os.environ["AWS_REGION"]).get_secret_value(SecretId=os.environ["DB_SECRET_ARN"])
print(json.loads(s["SecretString"])["password"])'
  }
  admin_pw=""
  for i in $(seq 1 30); do admin_pw=$(get_master_password 2>/dev/null) && break; echo "waiting for Secrets Manager access, retry $i"; sleep 10; done
  [ -n "$admin_pw" ]
  export PGPASSWORD="$admin_pw"
  ADMIN_CONN="host=$DB_HOST port=5432 dbname=novabank user=novabank_admin sslmode=verify-full sslrootcert=$tmp/global-bundle.pem"
  for i in $(seq 1 30); do psql "$ADMIN_CONN" -Atc "select 1" >/dev/null 2>&1 && break; echo "waiting for RDS, retry $i"; sleep 10; done

  # The app gets its own user: it owns its tables but can do nothing else on the server.
  app_pw=$(openssl rand -hex 24)
  APP_PW="$app_pw" psql "$ADMIN_CONN" -v ON_ERROR_STOP=1 -q <<'SQL'
\getenv apppw APP_PW
SELECT count(*) > 0 AS role_exists FROM pg_roles WHERE rolname = 'novabank' \gset
\if :role_exists
  ALTER ROLE novabank WITH LOGIN PASSWORD :'apppw';
\else
  CREATE ROLE novabank WITH LOGIN PASSWORD :'apppw';
\endif
REVOKE CONNECT ON DATABASE novabank FROM PUBLIC;
GRANT CONNECT, TEMPORARY ON DATABASE novabank TO novabank;
GRANT USAGE, CREATE ON SCHEMA public TO novabank;
SQL
  unset PGPASSWORD admin_pw

  # The CA bundle is public, so a ConfigMap is fine. The backend mounts it at /etc/rds-ca.
  kubectl -n novabank create configmap rds-ca --from-file="$tmp/global-bundle.pem" --dry-run=client -o yaml | kubectl apply -f -
  # sslcertmode=disable: the app uses no client certificate, so do not look for one.
  jwt_secret=$(openssl rand -hex 32)
  printf 'DATABASE_URL=postgresql+psycopg://novabank:%s@%s:5432/novabank?sslmode=verify-full&sslrootcert=/etc/rds-ca/global-bundle.pem&sslcertmode=disable\nJWT_SECRET=%s\n' \
    "$app_pw" "$DB_HOST" "$jwt_secret" > "$tmp/backend.env"
  kubectl -n novabank create secret generic novabank-backend --from-env-file="$tmp/backend.env"
  rm -rf "$tmp"
  unset app_pw jwt_secret
  echo "app database user and secret created"
fi

# ---------- 4. Argo CD ----------
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
# --server-side: Argo CD's CRDs are too large for a normal client-side apply
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGOCD_VERSION/manifests/install.yaml"
# Lab: no single sign-on and no notifications, so switch those two off (less memory, less attack surface)
kubectl -n argocd scale deployment argocd-dex-server argocd-notifications-controller --replicas=0 || true
kubectl -n argocd wait --for=condition=Available deployment --all --timeout=600s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=600s
kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=120s

# ---------- 5. Hand over to GitOps: from now on every change is a Git commit ----------
for i in $(seq 1 30); do kubectl apply -f "$APP_MANIFEST" && break; echo "apply Application failed, retry $i"; sleep 10; done

kubectl get nodes
kubectl -n argocd get applications
touch /var/lib/novabank-bootstrap.done
