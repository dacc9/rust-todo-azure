# Tests for the kill switch runbook with Azure stubbed out (no Pester, no login).
# Run: pwsh -NoProfile -File infra/modules/cost-killswitch/Disable-AppIngress.Tests.ps1
$ErrorActionPreference = 'Stop'

$appId = '/subscriptions/s/resourceGroups/rg/providers/Microsoft.App/containerApps/frontend'
$runbook = Join-Path ([IO.Path]::GetTempPath()) "Disable-AppIngress-$PID.ps1"
(Get-Content -Raw "$PSScriptRoot/Disable-AppIngress.ps1.tftpl").
    Replace('${app_id}', $appId).Replace('${client_id}', 'client-id') |
    Set-Content $runbook

# Stubs: the runbook resolves these by name, so they replace the Az cmdlets. They run
# in the runbook's scope, so they read the test's variables via scope lookup and record
# calls by mutating a shared list instead of assigning to a variable.
$calls = [System.Collections.Generic.List[object]]::new()
function Connect-AzAccount { param([switch] $Identity, [string] $AccountId) }
function Invoke-AzRestMethod {
    param([string] $Method, [string] $Path, [string] $Payload)
    $calls.Add([pscustomobject]@{ Method = $Method; Path = $Path; Payload = $Payload })
    $status, $content = & $respond $Method $Path
    [pscustomobject]@{ StatusCode = $status; Content = $content }
}

function Assert($condition, [string] $message) {
    if (-not $condition) { throw "FAIL: $message" }
    Write-Output "ok - $message"
}

$enabledApp = '{"properties":{"configuration":{"ingress":{"external":true,"targetPort":8080}}}}'
$secrets    = '{"value":[{"name":"jwt-secret","keyVaultUrl":"https://kv/secrets/jwt-secret"}]}'

# 1. Ingress enabled: PUT without ingress, secret references sent back.
$calls.Clear()
$respond = { param($m, $p)
    if ($m -eq 'GET') { 200, $enabledApp } elseif ($m -eq 'POST') { 200, $secrets } else { 200, '{}' } }
& $runbook | Out-Null
$put = $calls | Where-Object Method -eq 'PUT'
$body = $put.Payload | ConvertFrom-Json
Assert ($put.Path -eq "$appId`?api-version=2024-03-01") 'PUTs the app at the right path'
Assert ($null -eq $body.properties.configuration.ingress) 'PUT body has no ingress'
Assert ($body.properties.configuration.secrets[0].keyVaultUrl -eq 'https://kv/secrets/jwt-secret') 'PUT body keeps the secret references'

# 2. Ingress already disabled: no PUT.
$calls.Clear()
$respond = { param($m, $p) 200, '{"properties":{"configuration":{"ingress":null}}}' }
$out = & $runbook
Assert (-not ($calls | Where-Object Method -eq 'PUT')) 'no PUT when ingress is already off'
Assert ("$out" -match 'already disabled') 'says ingress is already disabled'

# 3. ARM error: the run fails instead of reporting success.
$calls.Clear()
$respond = { param($m, $p) 403, '{"error":"AuthorizationFailed"}' }
$failed = $false
try { & $runbook | Out-Null } catch { $failed = $_.Exception.Message -match 'HTTP 403' }
Assert $failed 'throws on an HTTP error'

Remove-Item $runbook
