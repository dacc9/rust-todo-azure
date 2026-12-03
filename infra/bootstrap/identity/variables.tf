variable "github_subject_prefix" {
  # GitHub's immutable subject: owner and repo with their numeric IDs, so a deleted
  # and re-created (or renamed and re-registered) repo with the same name can't
  # inherit this trust. Read it with:
  #   gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
  description = "Start of the OIDC subject claim of the GitHub repo whose workflows may log in."
  type        = string
  default     = "repo:dacc9@68787889/rust-todo-azure@1482281774"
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
