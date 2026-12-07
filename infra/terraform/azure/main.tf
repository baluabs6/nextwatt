terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.110"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {}
}

data "azurerm_client_config" "me" {}

locals {
  backend_name  = "app-nextwatt-api-${var.env}"
  frontend_name = "app-nextwatt-web-${var.env}"
  backend_host  = "${local.backend_name}.azurewebsites.net"
  frontend_host = "${local.frontend_name}.azurewebsites.net"
}

resource "azurerm_resource_group" "rg" {
  name     = "rg-nextwatt-${var.env}"
  location = var.location
}

resource "random_password" "db" {
  length  = 32
  special = false
}

resource "random_password" "django" {
  length  = 64
  special = false
}

resource "azurerm_key_vault" "kv" {
  name                       = "kv-nextwatt-${var.env}"
  location                   = azurerm_resource_group.rg.location
  resource_group_name        = azurerm_resource_group.rg.name
  tenant_id                  = data.azurerm_client_config.me.tenant_id
  sku_name                   = "standard"
  purge_protection_enabled   = true
  soft_delete_retention_days = 30
}

resource "azurerm_key_vault_access_policy" "tf" {
  key_vault_id       = azurerm_key_vault.kv.id
  tenant_id          = data.azurerm_client_config.me.tenant_id
  object_id          = data.azurerm_client_config.me.object_id
  secret_permissions = ["Get", "List", "Set", "Delete", "Purge", "Recover"]
}

resource "azurerm_key_vault_access_policy" "app" {
  key_vault_id       = azurerm_key_vault.kv.id
  tenant_id          = data.azurerm_client_config.me.tenant_id
  object_id          = azurerm_linux_web_app.backend.identity[0].principal_id
  secret_permissions = ["Get", "List"]
}

resource "azurerm_postgresql_flexible_server" "pg" {
  name                         = "pg-nextwatt-${var.env}"
  resource_group_name          = azurerm_resource_group.rg.name
  location                     = azurerm_resource_group.rg.location
  version                      = "16"
  administrator_login          = "nextwatt"
  administrator_password       = random_password.db.result
  sku_name                     = var.pg_sku
  storage_mb                   = 65536
  backup_retention_days        = 14
  geo_redundant_backup_enabled = true
  zone                         = "1"

  high_availability {
    mode                      = "ZoneRedundant"
    standby_availability_zone = "2"
  }
}

resource "azurerm_postgresql_flexible_server_database" "db" {
  name      = "nextwatt"
  server_id = azurerm_postgresql_flexible_server.pg.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

resource "azurerm_postgresql_flexible_server_configuration" "wal" {
  name      = "wal_level"
  server_id = azurerm_postgresql_flexible_server.pg.id
  value     = "logical"
}

resource "azurerm_postgresql_flexible_server_firewall_rule" "azure_services" {
  name             = "allow-azure-services"
  server_id        = azurerm_postgresql_flexible_server.pg.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

resource "azurerm_redis_cache" "redis" {
  name                = "redis-nextwatt-${var.env}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  capacity            = 1
  family              = "C"
  sku_name            = "Standard"
  minimum_tls_version = "1.2"
}

resource "azurerm_key_vault_secret" "db_password" {
  name         = "db-password"
  value        = random_password.db.result
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [azurerm_key_vault_access_policy.tf]
}

resource "azurerm_key_vault_secret" "django_secret_key" {
  name         = "django-secret-key"
  value        = random_password.django.result
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [azurerm_key_vault_access_policy.tf]
}

resource "azurerm_key_vault_secret" "redis_url" {
  name         = "redis-url"
  value        = "rediss://:${azurerm_redis_cache.redis.primary_access_key}@${azurerm_redis_cache.redis.hostname}:6380/0"
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [azurerm_key_vault_access_policy.tf]
}

resource "azurerm_key_vault_secret" "splunk_hec" {
  name         = "splunk-hec-token"
  value        = var.splunk_hec_token
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [azurerm_key_vault_access_policy.tf]
}

resource "azurerm_container_registry" "acr" {
  name                = "acrnextwatt${var.env}"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  sku                 = "Standard"
}

resource "azurerm_service_plan" "plan" {
  name                = "asp-nextwatt-${var.env}"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  os_type             = "Linux"
  sku_name            = "P1v3"
}

resource "azurerm_linux_web_app" "backend" {
  name                = local.backend_name
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  service_plan_id     = azurerm_service_plan.plan.id
  https_only          = true

  identity {
    type = "SystemAssigned"
  }

  site_config {
    health_check_path                         = "/api/health/"
    health_check_eviction_time_in_min         = 5
    container_registry_use_managed_identity   = true

    application_stack {
      docker_image_name   = "nextwatt-backend:latest"
      docker_registry_url = "https://${azurerm_container_registry.acr.login_server}"
    }
  }

  app_settings = {
    WEBSITES_PORT           = "8000"
    CLOUD_REGION            = "azure"
    AZURE_KEY_VAULT_URL     = azurerm_key_vault.kv.vault_uri
    DB_HOST                 = azurerm_postgresql_flexible_server.pg.fqdn
    DB_SSLMODE              = "require"
    SPLUNK_HEC_URL          = var.splunk_hec_url
    SPLUNK_INDEX            = "nextwatt"
    ALLOWED_HOSTS           = local.backend_host
    CSRF_TRUSTED_ORIGINS    = "https://${local.frontend_host}"
    CORS_ORIGINS            = "https://${local.frontend_host}"
  }
}

resource "azurerm_linux_web_app" "frontend" {
  name                = local.frontend_name
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  service_plan_id     = azurerm_service_plan.plan.id
  https_only          = true

  identity {
    type = "SystemAssigned"
  }

  site_config {
    container_registry_use_managed_identity = true

    application_stack {
      docker_image_name   = "nextwatt-frontend:latest"
      docker_registry_url = "https://${azurerm_container_registry.acr.login_server}"
    }
  }

  app_settings = {
    WEBSITES_PORT = "80"
    BACKEND_URL   = "https://${local.backend_host}"
    BACKEND_HOST  = local.backend_host
  }
}

resource "azurerm_role_assignment" "backend_acr_pull" {
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_linux_web_app.backend.identity[0].principal_id
}

resource "azurerm_role_assignment" "frontend_acr_pull" {
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_linux_web_app.frontend.identity[0].principal_id
}
