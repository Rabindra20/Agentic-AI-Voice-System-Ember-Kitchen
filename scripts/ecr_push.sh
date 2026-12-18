#!/usr/bin/env bash
# ecr_push.sh — Build and push agent image to ECR using ecr-login helper.
# Run from the repo root: bash scripts/ecr_push.sh
set -euo pipefail

export AWS_PROFILE=834283091954_PowerUsers_IAM
export AWS_DEFAULT_REGION=us-west-2

ACCOUNT=834283091954
REGION=us-west-2
REPO="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com/rabindra-emberkitchen-demo-agent"

# Write auth token directly to temp Docker config (bypasses Windows credential store)
echo "Getting ECR token..."
TOKEN=$(aws ecr get-login-password --region us-west-2)
AUTH=$(echo -n "AWS:${TOKEN}" | base64 | tr -d '\n')

TMPDIR_CFG="$(mktemp -d)"
cat > "${TMPDIR_CFG}/config.json" << EOF
{"auths":{"834283091954.dkr.ecr.us-west-2.amazonaws.com":{"auth":"${AUTH}"}}}
EOF
export DOCKER_CONFIG="${TMPDIR_CFG}"
echo "Auth configured."

echo "Building agent image (linux/amd64, Docker V2 manifest)..."
docker build \
  --platform linux/amd64 \
  --provenance=false \
  -t ember-agent:latest \
  docker/agent/

echo "Tagging..."
docker tag ember-agent:latest "${REPO}:latest"

echo "Pushing to ECR..."
docker push "${REPO}:latest"

echo ""
echo "Done: ${REPO}:latest"
rm -rf "${TMPDIR_CFG}"
