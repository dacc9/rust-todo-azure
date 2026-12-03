output "frontend_url" {
  value = "https://${module.app.frontend_fqdn}"
}

output "key_vault_name" {
  value = module.keyvault.name
}

output "container_app_environment" {
  value = module.app.environment_name
}
