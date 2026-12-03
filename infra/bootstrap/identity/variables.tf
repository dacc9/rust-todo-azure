variable "github_repository" {
  description = "owner/name of the GitHub repo whose workflows may log in."
  type        = string
  default     = "dacc9/rust-todo-azure"
}

variable "resource_group_name" {
  description = "The app RG; every write role is scoped to it and nothing else."
  type        = string
  default     = "rg-rusttodo-dev"
}

variable "state_resource_group_name" {
  type    = string
  default = "rg-rusttodo-tfstate"
}

variable "state_storage_account_name" {
  description = "From envs/dev/backend.hcl (written by bootstrap.sh)."
  type        = string
}
