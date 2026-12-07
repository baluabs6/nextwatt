variable "env" {
  type    = string
  default = "prod"
}

variable "region" {
  type    = string
  default = "us-west-2"
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "db_security_group_id" {
  type = string
}

variable "redis_security_group_id" {
  type = string
}

variable "zone_id" {
  type = string
}

variable "app_domain" {
  type = string
}

variable "azure_backend_fqdn" {
  type = string
}

variable "aws_dr_alb_dns" {
  type = string
}

variable "splunk_hec_token" {
  type      = string
  sensitive = true
}
