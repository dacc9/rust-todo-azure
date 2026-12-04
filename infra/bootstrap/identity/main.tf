# GitHub Actions -> Azure with OIDC workload identity federation.
# No client secret exists anywhere: GitHub issues a short-lived signed token per job,
# Entra checks its issuer + subject against the federated credentials below and
# returns an Azure token that expires within the hour. Nothing to leak or rotate.
#
# Two identities, so write access requires the manual approval gate:
#   plan   <- main branch, pull requests      read-only (terraform plan)
#   deploy <- `production` environment only   write (terraform apply, deploy)
# A PR can change its own workflow file, so whatever the pull_request subject can do,
# any PR author can do. Keeping that identity read-only is what makes the
# `production` environment's required reviewer a real control.

data "azuread_client_config" "current" {}
data "azurerm_subscription" "current" {}

data "azurerm_resource_group" "app" {
  name = var.resource_group_name
}

data "azurerm_storage_account" "state" {
  name                = var.state_storage_account_name
  resource_group_name = var.state_resource_group_name
}

locals {
  issuer   = "https://token.actions.githubusercontent.com"
  audience = ["api://AzureADTokenExchange"] # the audience azure/login requests
  owners   = [data.azuread_client_config.current.object_id]
  # Data-plane roles are scoped to the one blob container that holds state.
  state_container_scope = "${data.azurerm_storage_account.state.id}/blobServices/default/containers/tfstate"
}

# --- plan identity (read-only) ---------------------------------------------

resource "azuread_application" "plan" {
  display_name = "gh-rust-todo-azure-plan"
  owners       = local.owners
}

resource "azuread_service_principal" "plan" {
  client_id = azuread_application.plan.client_id
  owners    = local.owners
}

resource "azuread_application_federated_identity_credential" "main" {
  #checkov:skip=CKV_AZURE_249: false positive; checkov 3.4.14 regex expects repo:OWNER/NAME and rejects GitHub's immutable repo:OWNER@ID/NAME@ID format. The subject is exact (no wildcards) and pinned to IDs.
  application_id = azuread_application.plan.id
  display_name   = "github-main"
  description    = "Workflows running on the main branch (e.g. drift-check plan)"
  issuer         = local.issuer
  audiences      = local.audience
  subject        = "${var.github_subject_prefix}:ref:refs/heads/main"
}

resource "azuread_application_federated_identity_credential" "pull_request" {
  #checkov:skip=CKV_AZURE_249: false positive; checkov 3.4.14 regex expects repo:OWNER/NAME and rejects GitHub's immutable repo:OWNER@ID/NAME@ID format. The subject is exact (no wildcards) and pinned to IDs.
  application_id = azuread_application.plan.id
  display_name   = "github-pull-request"
  description    = "terraform plan on pull requests (fork PRs get no OIDC token at all)"
  issuer         = local.issuer
  audiences      = local.audience
  subject        = "${var.github_subject_prefix}:pull_request"
}

resource "azurerm_role_assignment" "plan_reader" {
  scope                = data.azurerm_resource_group.app.id
  role_definition_name = "Reader"
  principal_id         = azuread_service_principal.plan.object_id
  principal_type       = "ServicePrincipal"
}

# Reader is missing one action terraform needs to refresh azurerm_container_app.
# It returns secret *definitions*; ours are Key Vault references, so no values.
resource "azurerm_role_definition" "plan_extra" {
  name        = "rusttodo-plan-container-app-read"
  scope       = data.azurerm_resource_group.app.id
  description = "Lets terraform plan read Container App secret definitions (Key Vault references only)."

  permissions {
    actions = ["Microsoft.App/containerApps/listSecrets/action"]
  }

  assignable_scopes = [data.azurerm_resource_group.app.id]
}

resource "azurerm_role_assignment" "plan_extra" {
  scope              = data.azurerm_resource_group.app.id
  role_definition_id = azurerm_role_definition.plan_extra.role_definition_resource_id
  principal_id       = azuread_service_principal.plan.object_id
  principal_type     = "ServicePrincipal"
}

# Read state only. PR plans run with -lock=false because taking the lock is a write.
resource "azurerm_role_assignment" "plan_state" {
  scope                = local.state_container_scope
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azuread_service_principal.plan.object_id
  principal_type       = "ServicePrincipal"
}

# --- deploy identity (write, behind the production environment) ------------

resource "azuread_application" "deploy" {
  display_name = "gh-rust-todo-azure-deploy"
  owners       = local.owners
}

resource "azuread_service_principal" "deploy" {
  client_id = azuread_application.deploy.client_id
  owners    = local.owners
}

resource "azuread_application_federated_identity_credential" "production" {
  #checkov:skip=CKV_AZURE_249: false positive; checkov 3.4.14 regex expects repo:OWNER/NAME and rejects GitHub's immutable repo:OWNER@ID/NAME@ID format. The subject is exact (no wildcards) and pinned to IDs.
  application_id = azuread_application.deploy.id
  display_name   = "github-env-production"
  description    = "Only jobs that declare `environment: production` (required reviewer)"
  issuer         = local.issuer
  audiences      = local.audience
  subject        = "${var.github_subject_prefix}:environment:production"
}

# Manage resources in the app RG only. Contributor can't grant roles or assign policy.
resource "azurerm_role_assignment" "deploy_contributor" {
  scope                = data.azurerm_resource_group.app.id
  role_definition_name = "Contributor"
  principal_id         = azuread_service_principal.deploy.object_id
  principal_type       = "ServicePrincipal"
}

# Terraform creates the policy assignments in envs/dev.
resource "azurerm_role_assignment" "deploy_policy" {
  scope                = data.azurerm_resource_group.app.id
  role_definition_name = "Resource Policy Contributor"
  principal_id         = azuread_service_principal.deploy.object_id
  principal_type       = "ServicePrincipal"
}

# Terraform also grants the app's managed identity "Key Vault Secrets User" (and you
# "Key Vault Secrets Officer"). Granting roles is normally Owner-level, so this uses
# RBAC Administrator with a condition: it can create/delete assignments of those two
# roles only. It can't make itself or anyone else Owner or Contributor.
data "azurerm_role_definition" "kv_secrets_user" {
  name  = "Key Vault Secrets User"
  scope = data.azurerm_resource_group.app.id
}

data "azurerm_role_definition" "kv_secrets_officer" {
  name  = "Key Vault Secrets Officer"
  scope = data.azurerm_resource_group.app.id
}

locals {
  # Looked up by name instead of hardcoding the built-in role GUIDs.
  allowed_roles = join(", ", [
    data.azurerm_role_definition.kv_secrets_user.role_definition_id,
    data.azurerm_role_definition.kv_secrets_officer.role_definition_id,
  ])
}

resource "azurerm_role_assignment" "deploy_rbac_admin" {
  scope                = data.azurerm_resource_group.app.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azuread_service_principal.deploy.object_id
  principal_type       = "ServicePrincipal"
  condition_version    = "2.0"
  condition            = <<-EOT
    (
     (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
     )
     OR
     (
      @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.allowed_roles}}
     )
    )
    AND
    (
     (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
     )
     OR
     (
      @Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.allowed_roles}}
     )
    )
  EOT
}

resource "azurerm_role_assignment" "deploy_state" {
  scope                = local.state_container_scope
  role_definition_name = "Storage Blob Data Contributor" # write state + take the lock
  principal_id         = azuread_service_principal.deploy.object_id
  principal_type       = "ServicePrincipal"
}

# --- Cost kill switch identity ------------------------------------------------
# Used by the Automation runbook that disables the frontend's ingress when the budget
# is spent (infra/modules/cost-killswitch). Created here rather than by CI because
# the deploy identity can only grant the two Key Vault roles (condition above).
resource "azurerm_user_assigned_identity" "killswitch" {
  name                = "id-rusttodo-killswitch"
  location            = data.azurerm_resource_group.app.location
  resource_group_name = data.azurerm_resource_group.app.name
  tags                = { project = "portfolio", managed_by = "terraform" } # `project` is required by policy
}

# Only what disabling ingress needs: read the app, read its secret references (the
# PUT has to send them back), write the app, and the environment join check that
# every container app PUT performs. No delete, nothing outside Container Apps.
resource "azurerm_role_definition" "killswitch" {
  name        = "rusttodo-cost-killswitch"
  scope       = data.azurerm_resource_group.app.id
  description = "Lets the cost kill switch disable Container App ingress."

  permissions {
    actions = [
      "Microsoft.App/containerApps/read",
      "Microsoft.App/containerApps/write",
      "Microsoft.App/containerApps/listSecrets/action",
      "Microsoft.App/managedEnvironments/join/action",
    ]
  }

  assignable_scopes = [data.azurerm_resource_group.app.id]
}

resource "azurerm_role_assignment" "killswitch" {
  scope              = data.azurerm_resource_group.app.id
  role_definition_id = azurerm_role_definition.killswitch.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.killswitch.principal_id
  principal_type     = "ServicePrincipal"
}
