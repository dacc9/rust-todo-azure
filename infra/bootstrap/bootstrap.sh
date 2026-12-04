#!/usr/bin/env bash
# One-time setup, run by a human with their own `az login` (Owner on the subscription).
# Creates what Terraform itself needs before it can run:
#   - the app resource group (CI's identity is scoped to it, so it can't create it)
#   - a separate resource group + storage account for Terraform remote state
# Safe to re-run. PowerShell equivalent: bootstrap.ps1
set -euo pipefail

LOCATION="${LOCATION:-westeurope}"
APP_RG="${APP_RG:-rg-rusttodo-dev}"
STATE_RG="${STATE_RG:-rg-rusttodo-tfstate}"
CONTAINER="tfstate"
TAGS=(project=portfolio managed_by=bootstrap)

SUB_ID="$(az account show --query id -o tsv)"
# Storage account names are global: derive a stable suffix from the subscription ID.
SA="sttfrusttodo$(printf '%s' "$SUB_ID" | sha1sum | cut -c1-6)"
ME="$(az ad signed-in-user show --query id -o tsv)"

echo "==> Registering resource providers (Terraform runs with registration disabled)"
for ns in Microsoft.App Microsoft.OperationalInsights Microsoft.Insights Microsoft.KeyVault \
          Microsoft.Network Microsoft.ManagedIdentity Microsoft.Storage Microsoft.Consumption \
          Microsoft.PolicyInsights Microsoft.Automation; do
  az provider register --namespace "$ns" --output none
done

echo "==> Resource groups"
az group create -n "$APP_RG" -l "$LOCATION" --tags "${TAGS[@]}" -o none
az group create -n "$STATE_RG" -l "$LOCATION" --tags "${TAGS[@]}" -o none

echo "==> State storage account $SA"
# State can contain sensitive values, so the account is locked down:
#   https-only + TLS 1.2   no plaintext or downgraded connections
#   no public blob access   a container can never be made anonymous-readable
#   no shared key access    no account keys/SAS that could leak; Entra ID + RBAC only
#   no cross-tenant replication
az storage account create -n "$SA" -g "$STATE_RG" -l "$LOCATION" \
  --sku Standard_LRS --kind StorageV2 \
  --https-only true --min-tls-version TLS1_2 \
  --allow-blob-public-access false --allow-shared-key-access false \
  --allow-cross-tenant-replication false \
  --tags "${TAGS[@]}" -o none

# Versioning + soft delete: a corrupted or deleted state file can be restored.
az storage account blob-service-properties update -n "$SA" -g "$STATE_RG" \
  --enable-versioning true \
  --enable-delete-retention true --delete-retention-days 7 \
  --enable-container-delete-retention true --container-delete-retention-days 7 -o none

SA_ID="$(az storage account show -n "$SA" -g "$STATE_RG" --query id -o tsv)"

echo "==> Granting you Storage Blob Data Contributor on the state account"
if [ -z "$(az role assignment list --assignee "$ME" --scope "$SA_ID" \
             --role "Storage Blob Data Contributor" --query '[].id' -o tsv)" ]; then
  az role assignment create --assignee-object-id "$ME" --assignee-principal-type User \
    --role "Storage Blob Data Contributor" --scope "$SA_ID" -o none
fi

echo "==> Container $CONTAINER (retrying while the role assignment propagates)"
for i in $(seq 1 12); do
  if az storage container create -n "$CONTAINER" --account-name "$SA" --auth-mode login -o none 2>/dev/null; then
    break
  fi
  [ "$i" = 12 ] && { echo "container create still failing after 2 min" >&2; exit 1; }
  sleep 10
done

BACKEND_HCL="$(dirname "$0")/../envs/dev/backend.hcl"
cat > "$BACKEND_HCL" <<EOF
# Written by infra/bootstrap/bootstrap.sh. Not secret: names only, access needs RBAC.
resource_group_name  = "$STATE_RG"
storage_account_name = "$SA"
EOF

IDENTITY_TFVARS="$(dirname "$0")/identity/terraform.tfvars"
cat > "$IDENTITY_TFVARS" <<EOF
# Written by infra/bootstrap/bootstrap.sh.
state_storage_account_name = "$SA"
EOF

echo
echo "Done. Wrote $BACKEND_HCL and $IDENTITY_TFVARS"
echo "Next (Phase 2): cd infra/bootstrap/identity && terraform init -backend-config=../../envs/dev/backend.hcl && terraform apply"
