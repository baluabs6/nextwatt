output "backend_url" {
  value = "https://${azurerm_linux_web_app.backend.default_hostname}"
}

output "frontend_url" {
  value = "https://${azurerm_linux_web_app.frontend.default_hostname}"
}

output "key_vault_url" {
  value = azurerm_key_vault.kv.vault_uri
}

output "pg_fqdn" {
  value = azurerm_postgresql_flexible_server.pg.fqdn
}

output "acr_login_server" {
  value = azurerm_container_registry.acr.login_server
}
