#!/usr/bin/env bash
set -euo pipefail

dk_green    () { printf "\e[38;5;35m" ; "$@" ; printf "\e[0m"; }  # 256 colours https://gist.github.com/fnky/458719343aabd01cfb17a3a4f7296797
purple() { printf "\e[35m"      ; "$@" ; printf "\e[0m"; }

readonly PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly COMPOSE_PROJECT="ministack-demo"
readonly IMAGE_NAME="s3-item-watcher:local"
readonly MINISTACK_URL="http://localhost:4566"
readonly AWS_REGION="eu-west-2"
readonly ECR_REGISTRY="localhost:4566"
readonly ECR_REPOSITORY="s3-item-watcher"
readonly ECR_IMAGE="$ECR_REGISTRY/$ECR_REPOSITORY:local"

cd "$PROJECT_ROOT"

# MiniStack uses these fixed local credentials; no AWS account is contacted.
export AWS_ACCESS_KEY_ID="test"
export AWS_SECRET_ACCESS_KEY="test"
export AWS_DEFAULT_REGION="$AWS_REGION"

purple echo "Starting MiniStack with Docker-backed ECS support..."
docker compose -p "$COMPOSE_PROJECT" up -d

purple echo "Waiting for MiniStack..."
for _ in {1..30}; do
  if curl --fail --silent "$MINISTACK_URL/_ministack/health" >/dev/null; then
    break
  fi
  sleep 1
done
curl --fail --silent "$MINISTACK_URL/_ministack/health" >/dev/null

purple echo "Creating the local ECR repository..."
terraform -chdir=terraform init
terraform -chdir=terraform apply --auto-approve \
  -target=aws_ecr_repository.s3_item_watcher

purple echo "Building and publishing $ECR_IMAGE..."
docker build --tag "$IMAGE_NAME" .
aws ecr get-login-password \
  --endpoint-url "$MINISTACK_URL" \
  --region "$AWS_REGION" | docker login \
  --username AWS \
  --password-stdin "$ECR_REGISTRY"
docker tag "$IMAGE_NAME" "$ECR_IMAGE"
docker push "$ECR_IMAGE"

purple echo "Applying the local ECS resources..."
if terraform -chdir=terraform state list | grep --quiet '^aws_ecs_service\.s3_item_watcher$'; then
  purple echo "Replacing the existing ECS service to launch a fresh task..."
  terraform -chdir=terraform apply --auto-approve \
    -replace=aws_ecs_service.s3_item_watcher \
    -var="container_image=$ECR_IMAGE"
else
  terraform -chdir=terraform apply --auto-approve \
    -var="container_image=$ECR_IMAGE"
fi

purple echo "Waiting for the task HTTP API at http://localhost:8080/health..."
for _ in {1..30}; do
  health_response="$(curl --fail --silent http://localhost:8080/health || true)"
  if grep --quiet '"status"[[:space:]]*:[[:space:]]*"ok"' <<<"$health_response"; then
    break
  fi
  sleep 1
done

health_response="$(curl --fail --silent http://localhost:8080/health || true)"
if ! grep --quiet '"status"[[:space:]]*:[[:space:]]*"ok"' <<<"$health_response"; then
  echo "ECS task API did not become healthy. Last response: ${health_response:-<no response>}" >&2
  exit 1
fi

echo "$health_response"
dk_green echo "Deployment complete. List discovered objects at http://localhost:8080/items"
curl -s http://localhost:8080/items | jq

# Add other objects with
#AWS_REQUEST_CHECKSUM_CALCULATION=when_required \
#AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test \
#aws s3api put-object \
#  --bucket my-tf-test-bucket \
#  --key my-file.txt \
#  --body ./my-file.txt \
#  --endpoint-url http://localhost:4566 \
#  --region eu-west-2
