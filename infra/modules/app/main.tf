variable "name_suffix" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "log_analytics_workspace_id" {
  type = string
}

variable "key_vault_id" {
  type = string
}

variable "key_vault_uri" {
  type = string
}

variable "infrastructure_subnet_id" {
  description = "Subnet for VNet integration, or null to run without it (VNet integration adds a load balancer + public IP that cost more than the budget)."
  type        = string
  default     = null
}

variable "backend_image" {
  description = "Image used when the app is first created. Later releases are rolled out by CI (az containerapp update), see ignore_changes below."
  type        = string
}

variable "frontend_image" {
  type = string
}

variable "tags" {
  type = map(string)
}

# --- Identity: the app's only way to read secrets --------------------------

# User-assigned (not system-assigned) so the identity and its role assignment exist
# BEFORE the container app is created; the first revision can then resolve Key Vault
# references immediately instead of failing until a second deploy.
resource "azurerm_user_assigned_identity" "app" {
  name                = "id-${var.name_suffix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

# Least privilege: read secret values in this one vault. Can't list keys, can't
# write, can't touch any other vault.
resource "azurerm_role_assignment" "kv_secrets_user" {
  scope                = var.key_vault_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
  principal_type       = "ServicePrincipal"
}

# --- Environment -------------------------------------------------------------

resource "azurerm_container_app_environment" "this" {
  name                     = "cae-${var.name_suffix}"
  location                 = var.location
  resource_group_name      = var.resource_group_name
  infrastructure_subnet_id = var.infrastructure_subnet_id
  # Logs go through Azure Monitor so they're routed by the diagnostic setting below
  # (same mechanism as Key Vault) instead of a workspace shared key.
  logs_destination = "azure-monitor"

  # Zero trust inside the environment: the platform's Envoy proxies encrypt app-to-app
  # traffic with mTLS, so frontend -> backend is encrypted even though nginx calls
  # http://backend. No certificates to manage in the apps. Preview feature at the time
  # of writing; see docs/decisions.md for the fallback.
  mutual_tls_enabled = true

  # Workload-profiles env with only the free-grant Consumption profile: scales to zero,
  # and needs a /27 subnet instead of /23 if VNet integration is turned on.
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  tags = var.tags
}

resource "azurerm_monitor_diagnostic_setting" "cae" {
  name                       = "to-log-analytics"
  target_resource_id         = azurerm_container_app_environment.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  enabled_log {
    category_group = "allLogs" # console (stdout/stderr) + system logs
  }
}

# --- Backend -----------------------------------------------------------------

resource "azurerm_container_app" "backend" {
  # The name is also the internal DNS name: the frontend's nginx proxies to http://backend.
  name                         = "backend"
  container_app_environment_id = azurerm_container_app_environment.this.id
  resource_group_name          = var.resource_group_name
  revision_mode                = "Single"
  workload_profile_name        = "Consumption" # Azure sets this anyway; without it every plan shows drift
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app.id]
  }

  # Key Vault references: the platform fetches the values with the managed identity.
  # The values never appear in Terraform state, tfvars, or the pipeline. Versionless
  # IDs, so rotating a secret only needs a new revision, not a Terraform change.
  secret {
    name                = "database-url"
    key_vault_secret_id = "${var.key_vault_uri}secrets/database-url"
    identity            = azurerm_user_assigned_identity.app.id
  }

  secret {
    name                = "jwt-secret"
    key_vault_secret_id = "${var.key_vault_uri}secrets/jwt-secret"
    identity            = azurerm_user_assigned_identity.app.id
  }

  ingress {
    # Not reachable from the internet; only other apps in this environment can call it.
    external_enabled = false
    target_port      = 3000
    # The app speaks plain HTTP only to its local Envoy proxy; between apps the traffic
    # is mTLS-encrypted (mutual_tls_enabled on the environment). Users reach the app
    # over HTTPS via the frontend.
    allow_insecure_connections = true

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 0 # scale to zero: no requests, no bill
    max_replicas = 2 # caps cost (and blast radius) under a traffic spike

    container {
      name   = "backend"
      image  = var.backend_image
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name        = "DATABASE_URL"
        secret_name = "database-url"
      }
      env {
        name        = "JWT_SECRET"
        secret_name = "jwt-secret"
      }
      env {
        name  = "PORT"
        value = "3000"
      }
      env {
        name  = "RUST_LOG"
        value = "info"
      }

      liveness_probe {
        transport = "HTTP"
        port      = 3000
        path      = "/healthz"
      }
      readiness_probe {
        transport = "HTTP"
        port      = 3000
        path      = "/healthz"
      }
    }
  }

  # Terraform owns the infrastructure; CI owns releases. Without this, every
  # terraform apply would roll the image back to the value it was created with.
  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }

  depends_on = [azurerm_role_assignment.kv_secrets_user]
}

# --- Frontend ----------------------------------------------------------------

resource "azurerm_container_app" "frontend" {
  name                         = "frontend"
  container_app_environment_id = azurerm_container_app_environment.this.id
  resource_group_name          = var.resource_group_name
  revision_mode                = "Single"
  workload_profile_name        = "Consumption" # Azure sets this anyway; without it every plan shows drift
  tags                         = var.tags

  ingress {
    external_enabled           = true
    target_port                = 8080  # nginx-unprivileged: non-root can't bind to ports below 1024
    allow_insecure_connections = false # HTTP is redirected to HTTPS

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 0
    max_replicas = 2

    container {
      name   = "frontend"
      image  = var.frontend_image
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name  = "BACKEND_URL"
        value = "http://backend"
      }

      liveness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/"
      }
      readiness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/"
      }
    }
  }

  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }
}

output "frontend_fqdn" {
  value = azurerm_container_app.frontend.ingress[0].fqdn
}

output "frontend_id" {
  value = azurerm_container_app.frontend.id
}

output "environment_name" {
  value = azurerm_container_app_environment.this.name
}

output "identity_principal_id" {
  value = azurerm_user_assigned_identity.app.principal_id
}
