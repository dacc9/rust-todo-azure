variable "resource_group_name" {
  description = "Created by infra/bootstrap (the CI identity is scoped to this RG and can't create it)."
  type        = string
  default     = "rg-rusttodo-dev"
}

variable "enable_private_endpoint" {
  description = "Private networking: VNet-integrated Container Apps env + Key Vault private endpoint, Key Vault public access off. Off by default because the private endpoint and the env's load balancer/public IP bill hourly."
  type        = bool
  default     = false
}

variable "secrets_officer_object_id" {
  description = "Your Entra object ID (az ad signed-in-user show --query id -o tsv). Gets write access to Key Vault secrets."
  type        = string
}

variable "budget_alert_email" {
  description = "Where budget alerts go."
  type        = string
  sensitive   = true # keeps the address out of plan output, which is posted to public PRs
}

variable "budget_start_date" {
  description = "First day of the month the budget starts in (Azure requires the 1st)."
  type        = string
  default     = "2026-12-01T00:00:00Z"
}

variable "backend_image" {
  description = "Only used on first creation; CI rolls out later images."
  type        = string
  default     = "ghcr.io/dacc9/rust-todo-azure/backend:latest"
}

variable "frontend_image" {
  type    = string
  default = "ghcr.io/dacc9/rust-todo-azure/frontend:latest"
}
