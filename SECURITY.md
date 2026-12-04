# Security policy

## Reporting a vulnerability

Please report it privately through **GitHub → Security → Report a vulnerability** (private
vulnerability reporting) rather than in a public issue. This is a portfolio project maintained by one
person; expect a reply within a week. Only the latest commit on `main` (what's deployed) is supported.

## Verifying what's deployed

Every image on `main` is signed keylessly with cosign. The signing identity is this repository's
workflow on `main`, recorded in the public Sigstore transparency log. Anyone can check that an image
was built by this pipeline:

```bash
IMG=ghcr.io/dacc9/rust-todo-azure/backend@sha256:<digest>
cosign verify "$IMG" \
  --certificate-identity https://github.com/dacc9/rust-todo-azure/.github/workflows/ci-cd.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
# SBOM (SPDX), attested by the same identity:
cosign verify-attestation --type spdxjson "$IMG" \
  --certificate-identity https://github.com/dacc9/rust-todo-azure/.github/workflows/ci-cd.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

The digest running in Azure: `az containerapp show -g rg-rusttodo-dev -n backend --query properties.template.containers[0].image`.

## Secrets

| Secret | Lives in | Who can read it |
|---|---|---|
| `database-url` (Neon, `sslmode=verify-full`) | Key Vault | the app's managed identity (Key Vault Secrets User); the owner (Secrets Officer) |
| `jwt-secret` | Key Vault | same |
| `BUDGET_ALERT_EMAIL` | GitHub Actions secret | the `terraform plan` / `deploy` jobs (marked `sensitive` in Terraform, so it's redacted from plans posted to PRs) |

There are **no** cloud credentials anywhere: no service principal secret, no storage account key
(shared-key access is disabled on the state account), no registry password (images are public).
GitHub authenticates to Azure with a short-lived OIDC token per job.

**Rotation:**
- `az keyvault secret set` creates a new version.
- The apps reference the secret without a version, so a new revision picks it up:
  `az containerapp revision restart`, or just the next deploy.
- Rotating `jwt-secret` logs everyone out. Treat that as intended.

## Branch protection (`protect-main` ruleset)

Created once with `gh api`, kept here so it can be reviewed and recreated:

```bash
gh api -X POST repos/OWNER/REPO/rulesets --input - <<'EOF'
{
  "name": "protect-main", "target": "branch", "enforcement": "active", "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0, "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": false, "require_last_push_approval": false,
        "required_review_thread_resolution": true, "allowed_merge_methods": ["squash", "rebase"] } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": true, "do_not_enforce_on_create": false,
        "required_status_checks": [
          { "context": "test (fmt, clippy, unit tests)",        "integration_id": 15368 },
          { "context": "secrets (betterleaks)",                 "integration_id": 15368 },
          { "context": "sast (codeql rust)",                    "integration_id": 15368 },
          { "context": "sast (codeql actions)",                 "integration_id": 15368 },
          { "context": "sca (cargo-audit)",                     "integration_id": 15368 },
          { "context": "iac (terraform fmt/validate, checkov)", "integration_id": 15368 },
          { "context": "container (backend)",                   "integration_id": 15368 },
          { "context": "container (frontend)",                  "integration_id": 15368 },
          { "context": "terraform plan",                        "integration_id": 15368 } ] } },
    { "type": "code_scanning", "parameters": { "code_scanning_tools": [
        { "tool": "CodeQL", "security_alerts_threshold": "high_or_higher", "alerts_threshold": "errors" } ] } }
  ]
}
EOF
```

- **`integration_id: 15368`** is the GitHub Actions app. A status with the same name posted any
  other way doesn't satisfy the check, for example by a token calling the statuses API.
- **0 required approvals:** GitHub never counts an author's own approval, so with one maintainer,
  requiring one would block every merge. The human sign-off happens at the `production`
  environment instead.
- **No bypass actors**, including admins.

## Known and accepted

| Item | Why it's accepted |
|---|---|
| Placeholder credentials in the history of the original `rust-todo` repo (`todo:todo`, `change-me-in-production`) | Local-dev placeholders; never used anywhere real. Not part of this repo's history. One remains here in `backend/.env.example` (triaged in `.betterleaksignore`). |
| Key Vault reachable over the public endpoint (with `enable_private_endpoint = false`) | Access still requires Entra auth + RBAC; the private endpoint bills hourly. Flip the flag to close it. Inline `#checkov:skip` reasons in `infra/modules/keyvault`. |
| Container Apps mTLS is a preview feature | Encrypts app-to-app traffic without managing certificates. If it's withdrawn, the fallback is in [docs/decisions.md](docs/decisions.md#mtls-between-apps). |
| `chrono` reported unmaintained (RUSTSEC-2026-0543) | Warning, not a vulnerability; no maintained drop-in replacement yet. cargo-audit reports it on every run, so it won't be forgotten. |
| The cost kill switch's webhook URL is a bearer credential | It's in Terraform state (private storage, Entra-only access), expires after a year, and can only start a runbook that switches the app off. Azure Monitor action groups can't call a runbook any other way. |
| Neon (outside Azure) holds the data | Free tier, scales to zero like the app. Connection uses TLS with full certificate verification. |
