output "frontend_url" {
  # Null while ingress is disabled (paused, or the cost kill switch fired); a plan in
  # that state must still work, and apply turns ingress back on.
  value = module.app.frontend_fqdn == null ? null : "https://${module.app.frontend_fqdn}"
}

output "key_vault_name" {
  value = module.keyvault.name
}

output "container_app_environment" {
  value = module.app.environment_name
}
