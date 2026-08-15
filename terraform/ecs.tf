locals {
  service_name = "s3-item-watcher"
  bucket_name  = "my-tf-test-bucket"
  default_vpc  = "vpc-00000001"
}

resource "aws_cloudwatch_log_group" "s3_item_watcher" {
  name              = "/ecs/${local.service_name}"
  retention_in_days = 14
}

resource "aws_iam_role" "ecs_task_execution" {
  name = "${local.service_name}-execution"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role" "s3_item_watcher" {
  name               = "${local.service_name}-task"
  assume_role_policy = aws_iam_role.ecs_task_execution.assume_role_policy
}

resource "aws_iam_role_policy" "s3_item_watcher" {
  name = "list-watched-bucket"
  role = aws_iam_role.s3_item_watcher.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:ListBucket"]
      Resource = "arn:aws:s3:::${local.bucket_name}"
    }]
  })
}

resource "aws_ecr_repository" "s3_item_watcher" {
  name                 = local.service_name
  image_tag_mutability = "MUTABLE"
}

resource "aws_ecs_cluster" "s3_item_watcher" {
  name = local.service_name
}

resource "aws_subnet" "s3_item_watcher" {
  vpc_id            = local.default_vpc
  cidr_block        = "10.0.250.0/24"
  availability_zone = "${local.region}a"

  tags = {
    Name = "${local.service_name}-local"
  }
}

resource "aws_security_group" "s3_item_watcher" {
  name        = "${local.service_name}-task"
  description = "Allow HTTP access to the local ECS task"
  vpc_id      = local.default_vpc

  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_ecs_task_definition" "s3_item_watcher" {
  family                   = local.service_name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.s3_item_watcher.arn

  container_definitions = jsonencode([{
    name         = local.service_name
    image        = var.container_image
    essential    = true
    portMappings = [{ containerPort = 8080, hostPort = 8080, protocol = "tcp" }]
    environment = [
      { name = "S3_BUCKET_NAME", value = local.bucket_name },
      { name = "POLL_INTERVAL_SECONDS", value = "10" },
      { name = "AWS_ENDPOINT_URL", value = "http://ministack:4566" },
      { name = "AWS_ACCESS_KEY_ID", value = "test" },
      { name = "AWS_SECRET_ACCESS_KEY", value = "test" },
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.s3_item_watcher.name
        awslogs-region        = local.region
        awslogs-stream-prefix = "ecs"
      }
    }
  }])

  depends_on = [aws_ecr_repository.s3_item_watcher]
}

resource "aws_ecs_service" "s3_item_watcher" {
  name            = local.service_name
  cluster         = aws_ecs_cluster.s3_item_watcher.id
  task_definition = aws_ecs_task_definition.s3_item_watcher.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = [aws_subnet.s3_item_watcher.id]
    security_groups  = [aws_security_group.s3_item_watcher.id]
    assign_public_ip = true
  }
}

output "s3_item_watcher_url" {
  description = "Local URL of the ECS task API."
  value       = "http://localhost:8080"
}

output "s3_item_watcher_ecr_repository_url" {
  description = "MiniStack ECR repository URI for the service image."
  value       = aws_ecr_repository.s3_item_watcher.repository_url
}
