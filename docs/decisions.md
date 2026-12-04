# Design decisions

Each entry covers what was chosen, why, and what it costs. Short on purpose: this is the "why" behind
the code, not a tutorial.

## Identity and access

### OIDC federation instead of a service principal secret
GitHub mints a signed token per job; Entra exchanges it for an Azure token only if the issuer and
subject match a federated credential. Nothing long-lived exists to leak, rotate, or forget in a
log. **Cost:** none in practice; the setup is a one-time Terraform layer.

### Two identities: read-only for plans, write only after approval
- **`gh-rust-todo-azure-plan`** is used by PRs and `main`.
  - Its roles: Reader, plus `listSecrets` for Container Apps, plus Storage Blob Data *Reader* on the state container.
  - A PR can edit its own workflow file. So whatever the `pull_request` subject can do, any PR author can do. Here that means reading, never writing.
- **`gh-rust-todo-azure-deploy`** is federated only to the subject `environment:production`.
  - GitHub issues that subject only to jobs in the `production` environment, which needs approval and is limited to `main`.
  - It has Contributor and Resource Policy Contributor (for the policy assignments) on the app resource group only.
  - It can grant roles (RBAC Administrator), but an ABAC condition limits it to the two Key Vault secret roles. Without the condition, it could make itself Owner.

**Cost:** two sets of federated credentials and the same variable name at two scopes. `vars.AZURE_CLIENT_ID` resolves to the deploy identity only inside the environment.

### Immutable OIDC subjects
GitHub issues this repo's tokens as `repo:dacc9@68787889/rust-todo-azure@1482281774:...`, with
numeric owner and repo IDs. The credentials match that exact string. If the repo were deleted and
someone registered the same name, the IDs would differ and Azure would refuse them. checkov's
CKV_AZURE_249 regex predates this format, so it's skipped inline, with that reason.

### Bootstrap and identities are applied by a human, never by CI
The pipeline can't create the resource group it's scoped to, and it must never be able to create
identities or grant itself roles. Doing so would undo every control above. So
`infra/bootstrap` runs once, locally, with the owner's `az login`.

## Platform

### Azure Container Apps (Consumption) instead of AKS or App Service
- Scales to zero.
- The free grant covers a portfolio app.
- Gives HTTPS ingress, internal-only apps, managed identity, Key Vault references and mTLS with no cluster to patch.

**Cost:** less control than Kubernetes (no network policies, no admission controllers). Cold starts of up to a minute.

### ghcr.io instead of Azure Container Registry
- ACR's cheapest tier bills every day. ghcr is free for public images.
- Public images mean Container Apps pulls without any registry credential, so there's nothing to store or rotate.
- Integrity comes from cosign signatures and digest pinning, not from the registry being private.

**Cost:** images are public (fine for open source code), and the registry sits outside Azure's network.

### Neon instead of Azure Database for PostgreSQL
Flexible Server's smallest tier bills around the clock and would break the $5 budget on its own.
Neon's free tier scales to zero like the app. The connection string lives in Key Vault. TLS uses
`sslmode=verify-full`, because sqlx ships Mozilla's CA roots via webpki-roots. The *direct* endpoint
is used because sqlx migrations take a Postgres advisory lock, which the pooled (PgBouncer) endpoint doesn't support.
**Cost:** data lives outside Azure, in a second vendor's free tier with its own limits.

### Private endpoint behind a flag
`enable_private_endpoint = true` does three things:
- moves the Container Apps environment into the VNet's `/27`,
- adds a Key Vault private endpoint (`/29`) with a private DNS zone,
- turns Key Vault public access off.

It's **off by default** because the private endpoint and the VNet-integrated environment bill hourly, which exceeds the budget.
With it off, Key Vault is reachable on its public endpoint, but every request still needs Entra auth
and RBAC. The checkov findings this causes are skipped inline, with that reason.

### Network: VNet `10.0.0.0/24`, NSG allows 443 only
- **Sizes:** `/27` is the smallest subnet a workload-profiles environment accepts. `/29` is enough for one private endpoint.
- **Address space:** a `/24` leaves room and doesn't overlap the usual home and VPN ranges.
- **NSG:** inbound only 443 from the internet. Ingress terminates HTTPS and redirects HTTP itself, so port 80 has no reason to be open (CKV_AZURE_160).

### mTLS between apps
nginx calls `http://backend`. The environment's Envoy proxies encrypt that hop with mTLS
(`mutual_tls_enabled`), so internal traffic is encrypted without managing certificates in either
app. It's a **preview** feature. If it's withdrawn, the fallback is to terminate TLS in the backend
with a Key Vault certificate, or to accept unencrypted traffic inside the environment's isolated network
and document that.

### Secrets as Key Vault references, read by a managed identity
The platform resolves `database-url` and `jwt-secret` with a user-assigned identity that has *Key
Vault Secrets User* on that one vault. Values never appear in Terraform state, tfvars, the pipeline,
or the image. Versionless references mean that rotating a secret needs only a restart, not a Terraform change.

The identity is *user*-assigned so the identity and its role exist before the app does. A
system-assigned identity is only created with the app, so the first revision would fail to read
secrets until a second deploy.

## Pipeline

### One workflow, with publish and deploy gated on every check
The plan was to split it into `ci.yml` and `release.yml`. One workflow turned out simpler and safer:
- `needs:` guarantees that `publish` only runs after every gate passed, for the **same commit**.
- With two workflows, `workflow_run` would add a second trust boundary and a second place to pin permissions.

### Terraform owns infrastructure, CI owns releases
The container apps ignore changes to `image`. Otherwise every `terraform apply` would roll the image back
to the value the apps were created with. CI deploys with `az containerapp update` and an exact
`@sha256` digest, after `cosign verify` has checked that the signer was this repo's `main` workflow.
A tag can be re-pointed after the scan, but a digest can't.

### `terraform plan -lock=false` on PRs
Taking the state lock is a blob write, and the plan identity is read-only on purpose. The worst
case is a plan that reads state while an apply is running. That only affects the PR comment,
because deploy plans again from scratch.

### Deploy plans again instead of applying a saved plan file
- **Why not save the plan:** a saved plan contains every value in plaintext, sensitive ones included. On a public repo, workflow artifacts are downloadable by anyone signed in to GitHub.
- **What the approver sees instead:** the plan from the same run, in the job summary.
- **The trade-off:** the approval covers a commit, not a byte-exact plan.
- **Why that's acceptable:** deploy runs immediately after, with `concurrency: production` so only one runs at a time, and the plan identity can't change anything in between.

### Pinning, and what Dependabot doesn't cover
- **Actions** are pinned to commit SHAs, base images to digests and downloaded tools to SHA-256.
- **Dependabot** bumps cargo, Docker base images, compose, Actions and Terraform providers.
- **Bumped by hand:**
  - tool versions in `run:` steps (betterleaks, Trivy, Syft, cosign, cargo-audit, checkov, Terraform),
  - trunk and wasm-bindgen-cli in the frontend image (the CLI must equal the `wasm-bindgen` version in `frontend/Cargo.lock`),
  - cargo-auditable in the backend image.

### betterleaks instead of gitleaks
Same rule format and maintainer lineage (gitleaks' original author), actively developed, and releases signed with
Sigstore. The pinned binary's checksum file was verified against that signature before pinning.
Findings are ignored by **fingerprint** (commit, file, rule and line). So an ignore can never hide a
new secret in the same file.

### Trivy: fail on fixable HIGH/CRITICAL only
Unfixed CVEs can't be acted on, except by changing the base image, and failing on them would make
the gate permanently red. People learn to ignore a red gate. Every `.trivyignore` entry needs a
comment directly above it, and CI checks that. The scan also covers the Rust binary, because it's
built with cargo-auditable.

### cargo-auditable
Syft can't see which crates are compiled into a Rust binary, so the backend's SBOM listed only the
distroless OS packages. cargo-auditable embeds the `Cargo.lock` dependency list in the binary. The
signed SBOM now lists all ~190 crates, and Trivy scans them in the shipped image, not just in the lockfile.

### GitHub-hosted runners instead of self-hosted
A self-hosted runner on a public repo executes code from any fork PR on that machine. Hosted
runners are ephemeral, free for public repos, and isolated per job.

### Hardened images
- **backend:** distroless `cc` with `nonroot`. No shell or package manager, so very little to exploit or scan. The binary implements its own `healthcheck` subcommand, because there's no curl.
- **frontend:** `nginx-unprivileged` on 8080 as UID 101, with `apk upgrade` at build time, because even the latest base image lags behind Alpine's fixes.
- **Builds:** `trunk --offline`, so nothing is downloaded that isn't pinned.

### Cost kill switch
Pay-As-You-Go subscriptions can't have a spending limit, and a budget on its own only sends
email. So at 100% of *actual* spend, the budget triggers an action group, which starts
`Disable-AppIngress`: a PowerShell runbook in Azure Automation. It does what
`az containerapp ingress disable` does. The frontend is the only public entry point, so with no
ingress no request can wake the app, and it stays at zero replicas.

- **Its identity** is a user-assigned one with a custom role: read and write container apps, read
  their secret *references*, nothing else. It's created in the human-applied identity layer,
  because the deploy identity can't grant roles.
- **The trigger is a webhook**, whose URL is a bearer credential. It's stored in Terraform state
  (encrypted storage, Entra-only access) and expires after a year (`webhook_expiry`). It can only
  start this one runbook, which can only switch the app off. Azure Monitor calls it over the
  public endpoint, which is why the Automation account keeps local auth and public access
  (`CKV2_AZURE_24`, skipped inline).
- **Limits:** Azure's cost data lags by up to about a day, so this is a near-cap, not a hard cap.
  It switches the app off; it doesn't delete anything.
- **Tested** with Azure stubbed out (`Disable-AppIngress.Tests.ps1`, run in CI): ingress removed
  and secret references kept, nothing sent when already off, and HTTP errors fail the run.

## Account

### Pay-As-You-Go subscription in a university tenant
- The subscription has no spending limit, which is why the budget alert and the scale-to-zero defaults exist.
- It lives in the university's Entra tenant, so access may end after graduation. Teardown, or moving to a personal tenant, is in [runbook-teardown.md](runbook-teardown.md).
