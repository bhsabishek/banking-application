# NovaBank — Day 1 starter
A fictional banking sandbox, never for real funds or personal information.

## Application requirements
Python 3.12, Node.js 22, PostgreSQL 16, Git. Create a PostgreSQL database and user named novabank with ownership of the database. Supply DATABASE_URL and a random JWT_SECRET as environment variables. The example env file is documentation, not automatically loaded. Generate a secret with `python -c 'import secrets; print(secrets.token_hex(32))'`. Do not commit credentials.

Backend: from backend, create/activate a virtual environment, install requirements.txt with pip, export your environment variables, then run `uvicorn main:app --host 0.0.0.0 --port 8000`. Tables are created at startup. Frontend: from frontend, run `npm install` then `npm run dev`. Vite proxies /api to localhost:8000 by default. API docs: http://localhost:8000/docs. Frontend: http://localhost:5173.

## Interfaces
GET /health/live and /health/ready; POST /api/register and /api/login (username,password); GET /api/account; POST /api/transfers (recipient,amount integer minor units); GET /api/transfers. Authenticated routes use Bearer token. Every new account gets 1000 fictional credits (100000 minor units). Register alice and bob; transfer 2500 minor units from alice to bob; expected balances 975 and 1025 credits.

## Learner tasks
Write Dockerfiles, .dockerignore files, Compose YAML and Nginx config. Serve frontend static build with Nginx, proxy /api without stripping prefix, bind only frontend to localhost:3000, use internal service names, PostgreSQL named volume, readiness health checks and non-root application runtime. Do not expose DB or backend ports. Keep secrets out of Git. Test restart and persistence. Run `npm install` and commit the generated lockfile before using npm ci.

## Limitations
Demo only: no real banking controls, migrations, rate limiting, MFA, TLS, idempotency keys, comprehensive audit trail or production security review. Tokens held in memory; reload requires login. Database startup requires availability; configure health-based startup ordering. Dependency pins are starter selections, not a security certification. Test on a disposable local database, never production.

## Containers, CI and GitOps deployment
- `backend/Dockerfile`: Python 3.12 slim, runtime libraries + `main.py` only, non-root (uid 10001), port 8000.
- `frontend/Dockerfile`: Vite build stage, then unprivileged Nginx serving `dist/` on port 8080 and proxying `/api` to the Service named `backend`.
- `.github/workflows/ci.yml`: tests, builds, validates `k8s/`, smoke-tests both images on every PR. After a merge to `main` it pushes the images to Docker Hub and commits the new image tag to `k8s/overlays/prod/kustomization.yaml`. CI never talks to the cluster or to AWS.
- `k8s/`: Kustomize base (namespace with Pod Security `restricted`, backend, frontend, Ingress, default-deny NetworkPolicies) and the `prod` overlay that pins the image tags.
- `argocd/application.yaml`: tells Argo CD to keep the cluster identical to `k8s/overlays/prod` on `main` (auto-sync, prune, self-heal).
- `terraform/`: a custom VPC (public, app and data subnets in 2 AZs, NAT gateway), an Application Load Balancer, and one EC2 in a private subnet that boots as a single-node k3s cluster and installs Argo CD (`user_data.sh`). PostgreSQL runs on a private, encrypted RDS instance (`rds.tf`); the first-boot script creates the app's own database user and stores its credentials only in the cluster. After each transfer the backend queues an event on SQS and a Lambda function emails it through SES (`notifications.tf`, `notify_lambda.tf`, `lambda/notify/handler.py`); the backend pod gets its AWS permission through IRSA, with no stored keys.
- Runtime libraries are in `backend/requirements.txt`; test tools are in `backend/requirements-dev.txt`.

Flow: `git push` -> CI -> Docker Hub -> tag commit in Git -> Argo CD syncs -> rolling update. To roll back, revert the tag commit.

## Test
From backend run `pip install -r requirements-dev.txt`, then `pytest -q` with DATABASE_URL and JWT_SECRET set against a disposable PostgreSQL database. Integration tests create unique fictional users.
