output "rds_endpoint" {
  value = aws_db_instance.pg.address
}

output "redis_endpoint" {
  value = aws_elasticache_replication_group.redis.primary_endpoint_address
}

output "backup_bucket" {
  value = aws_s3_bucket.backup.bucket
}

output "secret_arn" {
  value = aws_secretsmanager_secret.app.arn
}
