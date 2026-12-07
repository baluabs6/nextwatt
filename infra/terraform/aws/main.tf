terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region = var.region
}

resource "random_password" "db" {
  length  = 32
  special = false
}

resource "random_password" "django" {
  length  = 64
  special = false
}

resource "aws_secretsmanager_secret" "app" {
  name = "nextwatt/${var.env}/app"
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id
  secret_string = jsonencode({
    DB_PASSWORD       = random_password.db.result
    DJANGO_SECRET_KEY = random_password.django.result
    REDIS_URL         = "rediss://${aws_elasticache_replication_group.redis.primary_endpoint_address}:6379/0"
    SPLUNK_HEC_TOKEN  = var.splunk_hec_token
  })
}

resource "aws_db_subnet_group" "db" {
  name       = "nextwatt-${var.env}"
  subnet_ids = var.private_subnet_ids
}

resource "aws_db_parameter_group" "pg" {
  name   = "nextwatt-${var.env}-pg16"
  family = "postgres16"

  parameter {
    name         = "rds.logical_replication"
    value        = "1"
    apply_method = "pending-reboot"
  }

  parameter {
    name         = "shared_preload_libraries"
    value        = "pglogical"
    apply_method = "pending-reboot"
  }
}

resource "aws_db_instance" "pg" {
  identifier                = "nextwatt-dr-${var.env}"
  engine                    = "postgres"
  engine_version            = "16"
  instance_class            = "db.t4g.large"
  allocated_storage         = 100
  storage_encrypted         = true
  db_name                   = "nextwatt"
  username                  = "nextwatt"
  password                  = random_password.db.result
  db_subnet_group_name      = aws_db_subnet_group.db.name
  parameter_group_name      = aws_db_parameter_group.pg.name
  vpc_security_group_ids    = [var.db_security_group_id]
  multi_az                  = true
  backup_retention_period   = 7
  skip_final_snapshot       = false
  final_snapshot_identifier = "nextwatt-dr-${var.env}-final"
}

resource "aws_elasticache_subnet_group" "redis" {
  name       = "nextwatt-${var.env}"
  subnet_ids = var.private_subnet_ids
}

resource "aws_elasticache_replication_group" "redis" {
  replication_group_id       = "nextwatt-${var.env}"
  description                = "Next Watt DR cache"
  engine                     = "redis"
  node_type                  = "cache.t4g.small"
  num_cache_clusters         = 2
  automatic_failover_enabled = true
  transit_encryption_enabled = true
  subnet_group_name          = aws_elasticache_subnet_group.redis.name
  security_group_ids         = [var.redis_security_group_id]
}

resource "aws_s3_bucket" "backup" {
  bucket = "nextwatt-dr-backups-${var.env}"
}

resource "aws_s3_bucket_public_access_block" "backup" {
  bucket                  = aws_s3_bucket.backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "backup" {
  bucket = aws_s3_bucket.backup.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "backup" {
  bucket = aws_s3_bucket.backup.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
  }
}

resource "aws_ecs_cluster" "dr" {
  name = "nextwatt-dr-${var.env}"
}

resource "aws_route53_health_check" "azure" {
  fqdn              = var.azure_backend_fqdn
  port              = 443
  type              = "HTTPS"
  resource_path     = "/api/health/"
  failure_threshold = 3
  request_interval  = 30
}

resource "aws_route53_record" "primary" {
  zone_id         = var.zone_id
  name            = var.app_domain
  type            = "CNAME"
  ttl             = 60
  records         = [var.azure_backend_fqdn]
  set_identifier  = "azure-primary"
  health_check_id = aws_route53_health_check.azure.id

  failover_routing_policy {
    type = "PRIMARY"
  }
}

resource "aws_route53_record" "secondary" {
  zone_id        = var.zone_id
  name           = var.app_domain
  type           = "CNAME"
  ttl            = 60
  records        = [var.aws_dr_alb_dns]
  set_identifier = "aws-dr"

  failover_routing_policy {
    type = "SECONDARY"
  }
}
