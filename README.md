# Ministack Demo

Ministack is a free, open-source local AWS emulator.  
Stackport is an AWS resource browser for local emulators (and real AWS accounts).  
Terraform is an Infrastructure as Code (IaC) orchestrator.

This project shows how terraform can be used to create AWS resources locally with ministack. 
The Stackport UI can be used for monitoring the resources created.

## Prerequisites
* [docker](https://docs.docker.com/desktop/setup/install/mac-install/)
* [aws-cli](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
* [terraform](https://developer.hashicorp.com/terraform/tutorials/aws-get-started/install-cli)
* [ministack](https://github.com/ministackorg/ministack) (Docker will pull image)
* [stackport](https://github.com/DaviReisVieira/stackport) (Docker will pull image)

## Run

Run ministack with stackport using docker compose:
```bash
docker compose up -d
```
The StackPort UI is available at http://localhost:8081

Health check - make sure the ministack services are available
```bash
curl http://localhost:4566/_ministack/health | jq
```

Reset all state  
⚠️ wipes every service back to empty (useful between test runs)
```bash
curl -X POST http://localhost:4566/_ministack/reset
```

## AWS CLI
Configure credentials
```bash
# Option A — environment variables (no profile needed)
export AWS_ACCESS_KEY_ID=test
export AWS_SECRET_ACCESS_KEY=test
export AWS_DEFAULT_REGION=eu-west-2
# Confirm
aws configure list

# Commands
aws --endpoint-url=http://localhost:4566 s3 mb s3://my-bucket
aws --endpoint-url=http://localhost:4566 sqs create-queue --queue-name my-queue
aws --endpoint-url=http://localhost:4566 dynamodb list-tables
aws --endpoint-url=http://localhost:4566 sts get-caller-identity

# Option B — named profile (must pass --profile on every command)
aws configure --profile local
# AWS Access Key ID: test
# AWS Secret Access Key: test
# Default region: us-east-1
# Default output format: json

# Confirm
aws configure list

# Commands
aws --profile local --endpoint-url=http://localhost:4566 s3 mb s3://my-bucket
aws --profile local --endpoint-url=http://localhost:4566 s3 cp ./file.txt s3://my-bucket/
aws --profile local --endpoint-url=http://localhost:4566 sqs create-queue --queue-name my-queue
aws --profile local --endpoint-url=http://localhost:4566 dynamodb list-tables
aws --profile local --endpoint-url=http://localhost:4566 sts get-caller-identity
```

## Terraform

Create/update resources in the `terraform/` directory.

```bash
cd terraform
```

Formatting
```bash
terraform fmt
```

Initialise workspace
```bash
terraform init
```

Validate
```bash
terraform validate
```

Plan changes, see what will change without making changes
```bash
terraform plan
```

Apply configuration  
This will create the resources defined in the `terraform/` directory
```bash
terraform apply
```

## S3 item watcher ECS service

The `Dockerfile` packages a small FastAPI service that watches the existing
`my-tf-test-bucket`. `GET /items` returns objects found during the first scan
and any objects discovered by subsequent polls. It polls every 10 seconds and
also provides `GET /health` for the ECS task health check.

This is a MiniStack-only project. Terraform uses its built-in default VPC
(`vpc-00000001`) and creates one subnet for the ECS task; no AWS account or
VPC inputs are needed. The task role permits only `s3:ListBucket` against this
bucket.

Run the unit tests with:

```bash
uv run --group dev pytest
```

### Deploy locally with MiniStack

MiniStack runs ECS tasks as Docker containers. Run the local deployment script
to start MiniStack with Docker-backed ECS, build and push the service image to
its local ECR registry, create the bucket, subnet, and ECS service. It requires
Docker, Terraform, and the AWS CLI:

```bash
./scripts/deploy-ministack-ecs.sh
```

The task API is then available at `http://localhost:8080/items`. The script
stops the optional Stackport container first because the task uses host port
`8080`.

## S3 operations
For some operations, such as s3 put-object, the AWS CLI defaults to the CRC64NVME checksum algorithm, which the MiniStack build doesn’t support. Explicitly set --checksum-algorithm SHA256 or tell the CLI to add request checksums only when the service requires them with:
```bash
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required
```
Put object
```bash
aws s3api put-object \
  --bucket my-tf-test-bucket \
  --key empty-object.txt \
  --endpoint-url http://localhost:4566 \
  --region eu-west-2
```