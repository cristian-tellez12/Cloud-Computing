# ---------------------------------------------------------------------------
# AWS version of the Azure setup (written, NOT deployed).
# Azure App Service  -> Elastic Beanstalk (Node.js)
# Application Insights / Log Analytics -> CloudWatch Logs
# Storage account    -> S3 bucket
# Azure SQL/Postgres -> RDS PostgreSQL (optional)
# ---------------------------------------------------------------------------

terraform {
  required_version = ">= 1.5"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 5.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region = var.region
}

# ---------------------------------------------------------------------------
# Variables
# ---------------------------------------------------------------------------
variable "project" {
  type    = string
  default = "cloudcomputing" # lowercase letters/numbers only (used in bucket names)
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "log_retention_days" {
  type    = number
  default = 30
}

variable "enable_postgres" {
  type    = bool
  default = false
}

# ---------------------------------------------------------------------------
# Naming and tags (same idea as the Azure file)
# ---------------------------------------------------------------------------
resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  name   = "${var.project}-${var.environment}"
  suffix = random_string.suffix.result
  tags = {
    project     = var.project
    environment = var.environment
    managed_by  = "terraform"
  }
}

# ---------------------------------------------------------------------------
# Monitoring: CloudWatch log group
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "app" {
  name              = "/app/${local.name}"
  retention_in_days = var.log_retention_days
  tags              = local.tags
}

# ---------------------------------------------------------------------------
# Storage: S3 bucket (private)
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "storage" {
  bucket = "${local.name}-${local.suffix}"
  tags   = local.tags
}

resource "aws_s3_bucket_public_access_block" "storage" {
  bucket                  = aws_s3_bucket.storage.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ---------------------------------------------------------------------------
# IAM roles that Elastic Beanstalk needs
# ---------------------------------------------------------------------------
resource "aws_iam_role" "eb_ec2" {
  name = "role-${local.name}-ec2"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "eb_web" {
  role       = aws_iam_role.eb_ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AWSElasticBeanstalkWebTier"
}

resource "aws_iam_instance_profile" "eb_ec2" {
  name = "profile-${local.name}"
  role = aws_iam_role.eb_ec2.name
}

resource "aws_iam_role" "eb_service" {
  name = "role-${local.name}-service"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "elasticbeanstalk.amazonaws.com" }
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "eb_service" {
  role       = aws_iam_role.eb_service.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSElasticBeanstalkEnhancedHealth"
}

# ---------------------------------------------------------------------------
# Web app: Elastic Beanstalk application + environment
# ---------------------------------------------------------------------------
data "aws_elastic_beanstalk_solution_stack" "node" {
  most_recent = true
  name_regex  = "^64bit Amazon Linux 2023 (.*) running Node.js 20(.*)$"
}

resource "aws_elastic_beanstalk_application" "app" {
  name = "app-${local.name}"
  tags = local.tags
}

resource "aws_elastic_beanstalk_environment" "app" {
  name                = "env-${local.name}-${local.suffix}"
  application         = aws_elastic_beanstalk_application.app.name
  solution_stack_name = data.aws_elastic_beanstalk_solution_stack.node.name
  tags                = local.tags

  setting {
    namespace = "aws:elasticbeanstalk:environment"
    name      = "EnvironmentType"
    value     = "SingleInstance" # no load balancer = cheaper
  }
  setting {
    namespace = "aws:elasticbeanstalk:environment"
    name      = "ServiceRole"
    value     = aws_iam_role.eb_service.name
  }
  setting {
    namespace = "aws:autoscaling:launchconfiguration"
    name      = "IamInstanceProfile"
    value     = aws_iam_instance_profile.eb_ec2.name
  }
  setting {
    namespace = "aws:ec2:instances"
    name      = "InstanceTypes"
    value     = var.instance_type
  }
  setting {
    namespace = "aws:elasticbeanstalk:cloudwatch:logs"
    name      = "StreamLogs"
    value     = "true"
  }
  setting {
    namespace = "aws:elasticbeanstalk:cloudwatch:logs"
    name      = "RetentionInDays"
    value     = tostring(var.log_retention_days)
  }
  setting {
    namespace = "aws:elasticbeanstalk:application:environment"
    name      = "ENVIRONMENT"
    value     = var.environment
  }

  # Only added when the database is enabled.
  dynamic "setting" {
    for_each = var.enable_postgres ? [1] : []
    content {
      namespace = "aws:elasticbeanstalk:application:environment"
      name      = "DB_HOST"
      value     = aws_db_instance.postgres[0].address
    }
  }
}

# ---------------------------------------------------------------------------
# OPTIONAL: RDS PostgreSQL. Turn on with enable_postgres = true.
# Uses the default VPC to keep the example short.
# ---------------------------------------------------------------------------
data "aws_vpc" "default" {
  default = true
}

resource "aws_security_group" "db" {
  count       = var.enable_postgres ? 1 : 0
  name        = "sg-${local.name}-db"
  description = "Allow Postgres from inside the VPC"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = [data.aws_vpc.default.cidr_block]
  }
  tags = local.tags
}

resource "random_password" "db" {
  count   = var.enable_postgres ? 1 : 0
  length  = 24
  special = false
}

resource "aws_db_instance" "postgres" {
  count                  = var.enable_postgres ? 1 : 0
  identifier             = "db-${local.name}-${local.suffix}"
  engine                 = "postgres"
  engine_version         = "16"
  instance_class         = "db.t3.micro"
  allocated_storage      = 20
  db_name                = "appdb"
  username               = "psqladmin"
  password               = random_password.db[0].result
  publicly_accessible    = false
  vpc_security_group_ids = [aws_security_group.db[0].id]
  skip_final_snapshot    = true # fine for a class project, not for production
  tags                   = local.tags
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------
output "app_url" {
  value = aws_elastic_beanstalk_environment.app.endpoint_url
}

output "storage_bucket" {
  value = aws_s3_bucket.storage.bucket
}
