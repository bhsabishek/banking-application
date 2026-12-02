#!/bin/bash
# First-boot script: turns this Ubuntu 24.04 (ARM64) instance into a single-node Kubernetes
# cluster (k3s) with Argo CD. Argo CD then keeps the cluster in sync with Git and deploys NovaBank.
# Log: /var/log/novabank-bootstrap.log   Done marker: /var/lib/novabank-bootstrap.done
set -euo pipefail
exec > >(tee -a /var/log/novabank-bootstrap.log) 2>&1
# No "set -x" anywhere: secrets are created below and must never reach the log.

K3S_VERSION="v1.37.2+k3s1"
ARGOCD_VERSION="v3.6.4"
APP_MANIFEST="https://raw.githubusercontent.com/bhsabishek/banking-application/main/argocd/application.yaml"

export DEBIAN_FRONTEND=noninteractive
# Ubuntu mirrors are sometimes briefly out of sync: retry instead of failing the whole boot.
for i in 1 2 3 4 5; do apt-get update -q && break; echo "apt update failed, retry $i"; sleep 10; done
apt-get install -y -q curl ca-certificates

# ---------- 1. k3s: lightweight, certified Kubernetes (includes Traefik ingress + local-path storage) ----------
# Lab shortcut: the official installer script is piped to sh. In production pin and verify the binary instead.
# The API server (6443) is NOT exposed: the security group only allows port 80, and kubectl runs on the node.
if ! command -v k3s >/dev/null 2>&1; then # skip when re-running this script on an existing node
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$K3S_VERSION" K3S_KUBECONFIG_MODE=600 sh -s - server --secrets-encryption
fi
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

for i in $(seq 1 60); do kubectl get nodes >/dev/null 2>&1 && break; sleep 5; done
kubectl wait --for=condition=Ready node --all --timeout=300s
# k3s creates CoreDNS a few seconds AFTER the node is Ready: wait for it to exist first
for i in $(seq 1 60); do kubectl -n kube-system get deployment coredns >/dev/null 2>&1 && break; sleep 5; done
kubectl -n kube-system rollout status deployment/coredns --timeout=300s

# ---------- 2. Application secrets: generated here, stored only in the cluster, never in Git ----------
kubectl create namespace novabank --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n novabank get secret novabank-backend >/dev/null 2>&1; then
  umask 077
  tmp=$(mktemp -d)
  db_password=$(openssl rand -hex 24)
  jwt_secret=$(openssl rand -hex 32)
  printf 'POSTGRES_PASSWORD=%s\n' "$db_password" > "$tmp/db.env"
  printf 'DATABASE_URL=postgresql+psycopg://novabank:%s@db:5432/novabank\nJWT_SECRET=%s\n' \
    "$db_password" "$jwt_secret" > "$tmp/backend.env"
  kubectl -n novabank create secret generic novabank-db --from-env-file="$tmp/db.env"
  kubectl -n novabank create secret generic novabank-backend --from-env-file="$tmp/backend.env"
  rm -rf "$tmp"
  unset db_password jwt_secret
  echo "secrets created in namespace novabank"
fi

# ---------- 3. Argo CD ----------
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
# --server-side: Argo CD's CRDs are too large for a normal client-side apply
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGOCD_VERSION/manifests/install.yaml"
# Lab: no single sign-on and no notifications, so switch those two off (less memory, less attack surface)
kubectl -n argocd scale deployment argocd-dex-server argocd-notifications-controller --replicas=0 || true
kubectl -n argocd wait --for=condition=Available deployment --all --timeout=600s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=600s
kubectl wait --for=condition=Established crd/applications.argoproj.io --timeout=120s

# ---------- 4. Hand over to GitOps: from now on every change is a Git commit ----------
for i in $(seq 1 30); do kubectl apply -f "$APP_MANIFEST" && break; echo "apply Application failed, retry $i"; sleep 10; done

kubectl get nodes
kubectl -n argocd get applications
touch /var/lib/novabank-bootstrap.done
