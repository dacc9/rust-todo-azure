# None of these are secrets: an ID is useless without a GitHub-signed token whose
# subject matches a federated credential. They're GitHub *variables*, not secrets.

output "gh_variable_commands" {
  description = "Run these once (needs the production environment to exist)."
  value       = <<-EOT
    gh variable set AZURE_TENANT_ID       --body ${data.azuread_client_config.current.tenant_id}
    gh variable set AZURE_SUBSCRIPTION_ID --body ${data.azurerm_subscription.current.subscription_id}
    gh variable set AZURE_CLIENT_ID       --body ${azuread_application.plan.client_id}
    gh variable set AZURE_CLIENT_ID       --body ${azuread_application.deploy.client_id} --env production
  EOT
}
