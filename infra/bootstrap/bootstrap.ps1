#Requires -Version 7
# One-time setup, run by a human with their own `az login` (Owner on the subscription).
# Same steps as bootstrap.sh; see the comments there for why each setting exists.
[CmdletBinding()]
param(
    [string]$Location = 'westeurope',
    [string]$AppRg    = 'rg-rusttodo-dev',
    [string]$StateRg  = 'rg-rusttodo-tfstate'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true  # fail on non-zero az exit codes

$Container = 'tfstate'
$Tags = @('project=portfolio', 'managed_by=bootstrap')

$SubId = az account show --query id -o tsv
$Hash = [System.Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes($SubId))
$Sa = 'sttfrusttodo' + ([Convert]::ToHexString($Hash).ToLower().Substring(0, 6))
$Me = az ad signed-in-user show --query id -o tsv

Write-Host '==> Registering resource providers'
foreach ($ns in 'Microsoft.App', 'Microsoft.OperationalInsights', 'Microsoft.Insights', 'Microsoft.KeyVault',
                'Microsoft.Network', 'Microsoft.ManagedIdentity', 'Microsoft.Storage', 'Microsoft.Consumption',
                'Microsoft.PolicyInsights', 'Microsoft.Automation') {
    az provider register --namespace $ns --output none
}

Write-Host '==> Resource groups'
az group create -n $AppRg -l $Location --tags @Tags -o none
az group create -n $StateRg -l $Location --tags @Tags -o none

Write-Host "==> State storage account $Sa"
az storage account create -n $Sa -g $StateRg -l $Location `
    --sku Standard_LRS --kind StorageV2 `
    --https-only true --min-tls-version TLS1_2 `
    --allow-blob-public-access false --allow-shared-key-access false `
    --allow-cross-tenant-replication false `
    --tags @Tags -o none

az storage account blob-service-properties update -n $Sa -g $StateRg `
    --enable-versioning true `
    --enable-delete-retention true --delete-retention-days 7 `
    --enable-container-delete-retention true --container-delete-retention-days 7 -o none

$SaId = az storage account show -n $Sa -g $StateRg --query id -o tsv

Write-Host '==> Granting you Storage Blob Data Contributor on the state account'
$existing = az role assignment list --assignee $Me --scope $SaId --role 'Storage Blob Data Contributor' --query '[].id' -o tsv
if (-not $existing) {
    az role assignment create --assignee-object-id $Me --assignee-principal-type User `
        --role 'Storage Blob Data Contributor' --scope $SaId -o none
}

Write-Host "==> Container $Container (retrying while the role assignment propagates)"
$PSNativeCommandUseErrorActionPreference = $false
for ($i = 1; $i -le 12; $i++) {
    az storage container create -n $Container --account-name $Sa --auth-mode login -o none 2>$null
    if ($LASTEXITCODE -eq 0) { break }
    if ($i -eq 12) { throw 'container create still failing after 2 min' }
    Start-Sleep -Seconds 10
}
$PSNativeCommandUseErrorActionPreference = $true

$BackendHcl = Join-Path $PSScriptRoot '../envs/dev/backend.hcl'
@"
# Written by infra/bootstrap/bootstrap.ps1. Not secret: names only, access needs RBAC.
resource_group_name  = "$StateRg"
storage_account_name = "$Sa"
"@ | Set-Content -Path $BackendHcl -Encoding utf8NoBOM

$IdentityTfvars = Join-Path $PSScriptRoot 'identity/terraform.tfvars'
@"
# Written by infra/bootstrap/bootstrap.ps1.
state_storage_account_name = "$Sa"
"@ | Set-Content -Path $IdentityTfvars -Encoding utf8NoBOM

Write-Host ''
Write-Host "Done. Wrote $BackendHcl and $IdentityTfvars"
Write-Host 'Next (Phase 2): cd infra/bootstrap/identity; terraform init -backend-config=../../envs/dev/backend.hcl; terraform apply'
