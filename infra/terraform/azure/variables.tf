variable "env" {
  type    = string
  default = "prod"
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "pg_sku" {
  type    = string
  default = "GP_Standard_D2s_v3"
}

variable "splunk_hec_url" {
  type = string
}

variable "splunk_hec_token" {
  type      = string
  sensitive = true
}
