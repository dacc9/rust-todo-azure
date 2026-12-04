# rust-todo-azure

A small Rust todo app (Axum API + Yew/WASM frontend), deployed to **Azure Container Apps** by a
GitHub Actions pipeline with a security gate at every stage. Nothing reaches production without passing
scanners, being signed, and a human approval. The pipeline holds no long-lived cloud credential.

**Live:** https://frontend.proudbeach-81785fd8.westeurope.azurecontainerapps.io
(scales to zero, so the first request after idle can take up to a minute)

The app itself is a university CI/CD project, originally deployed to local minikube
([dacc9/rust-todo](https://github.com/dacc9/rust-todo)). This repo is the Azure port, built as a
SecDevOps portfolio piece. Every control here has a reason, written down in
[docs/decisions.md](docs/decisions.md).

## Architecture

```mermaid
flowchart LR
  user([User]) -- HTTPS --> fe

  subgraph rg["rg-rusttodo-dev (Azure Policy: allowed region, required tag, no public storage)"]
    subgraph cae["Container Apps environment (Consumption, mTLS between apps)"]
      fe["frontend<br/>nginx-unprivileged, UID 101<br/>external ingress"]
      be["backend<br/>Axum on distroless, nonroot<br/>internal ingress only"]
    end
    id["User-assigned<br/>managed identity"]
    kv[("Key Vault<br/>RBAC, purge protection")]
    law[("Log Analytics<br/>0.1 GB/day cap")]
    budget["Budget $5/month"]
  end

  fe -- "/api (mTLS)" --> be
  be -. "secrets via Key Vault references" .-> id
  id -- "Key Vault Secrets User" --> kv
  be -- "TLS verify-full" --> neon[("Neon Postgres<br/>(free tier, Frankfurt)")]
  cae -- logs --> law
  kv -- audit logs --> law
  ghcr[("ghcr.io<br/>signed images")] -- "pull by digest" --> cae
```

- **The backend has no public endpoint.** Only the frontend's nginx can reach it, inside the environment.
- **Secrets never pass through Terraform or the pipeline.** The platform reads them from Key Vault
  with the app's managed identity. Terraform only knows the secret *names*.
- **Private networking is optional** (`enable_private_endpoint`). It moves the environment into the
  VNet and puts Key Vault behind a private endpoint. It's off by default because it bills hourly;
  see [decisions](docs/decisions.md#private-endpoint-behind-a-flag).

## Pipeline

One workflow, [.github/workflows/ci-cd.yml](.github/workflows/ci-cd.yml). It runs on every pull
request and every push to `main`.

```mermaid
flowchart LR
  subgraph gates["Gates (PRs and main, all required by the ruleset)"]
    test["test<br/>fmt, clippy, unit tests"]
    secrets["secrets<br/>betterleaks (full history)"]
    sast["sast<br/>CodeQL: Rust + workflows"]
    sca["sca<br/>cargo-audit"]
    iac["iac<br/>terraform validate, checkov"]
    container["container<br/>build + Trivy"]
    plan["terraform plan<br/>read-only identity, PR comment"]
  end
  gates --> publish["publish (main only)<br/>rebuild, Trivy, push by digest,<br/>SBOM, cosign sign + attest"]
  publish --> approve{{"production environment:<br/>human approval"}}
  approve --> deploy["deploy<br/>cosign verify, terraform apply,<br/>roll out by digest, smoke test"]
```

The `protect-main` ruleset makes `main` reachable only through a pull request where all seven gates
pass and CodeQL has no high or critical alert. It blocks force-pushes and deletion, and nobody can
bypass it, not even admins. Deploying needs a second, separate approval in the `production`
environment.

## Security controls

| Threat | Control | Where | Blocks on |
|---|---|---|---|
| Committed secret | betterleaks over full git history; pre-commit hook locally | `secrets` job, `.pre-commit-config.yaml` | any finding (false positives triaged by fingerprint in `.betterleaksignore`) |
| Vulnerable code patterns | CodeQL `security-extended`, Rust **and** the workflows | `sast` | high/critical alert (ruleset) |
| Vulnerable dependency | cargo-audit (RustSec) on both lockfiles; Dependabot for cargo, docker, actions, terraform | `sca`, `.github/dependabot.yml` | any advisory |
| Insecure infrastructure | checkov, tflint, `terraform validate` | `iac` | any failed check; each skip has an inline reason |
| Vulnerable image | Trivy on OS packages **and** the Rust binary (cargo-auditable) | `container`, again in `publish` | fixable HIGH/CRITICAL; every `.trivyignore` entry needs a justification (CI-checked) |
| Tampered image | cosign keyless signature + SPDX SBOM attestation; deploy verifies the signer is this repo's `main` workflow | `publish`, `deploy` | unsigned or wrongly-signed image |
| Image swapped after scan | deploy by `@sha256` digest, never by tag | `deploy` | — |
| Leaked cloud credential | no credential exists: GitHub OIDC → Entra federated credentials, tokens live minutes | `infra/bootstrap/identity` | — |
| Over-privileged pipeline | two identities. PRs and `main` get **read-only**; writes only in the approved `production` job. RBAC Administrator is limited by an ABAC condition to two roles | `infra/bootstrap/identity` | — |
| Malicious PR stealing secrets | no `pull_request_target`; fork PRs get no OIDC token; `permissions: {}` by default, granted per job | workflow | — |
| Compromised third-party action | every action pinned to a commit SHA; every downloaded binary checked against a SHA-256 | workflow, `.github/scripts/install-tool.sh` | hash mismatch |
| Unchecked change to `main` | ruleset: PR + all checks + up to date with `main`, checks accepted only from GitHub Actions | GitHub ruleset `protect-main` | — |
| Drift / click-ops | Azure Policy deny: allowed region, `project` tag, no public blob storage | `infra/envs/dev/main.tf` | non-compliant resource |
| Container escape impact | non-root users, distroless backend (no shell), pinned base digests | `*/Containerfile` | — |
| Secret exposure at runtime | Key Vault references via managed identity; vault in RBAC mode, purge protection, audit logs to Log Analytics | `infra/modules/{app,keyvault}` | — |
| Plaintext traffic | HTTPS only at ingress; mTLS between apps; Postgres `sslmode=verify-full` | Container Apps env, Key Vault secret | — |
| Runaway cost | $5 budget: alerts at 50% actual and 100% forecast; at 100% actual a **kill switch** (PowerShell runbook) takes the app off the internet. Scale to zero, max 2 replicas, Log Analytics daily cap | `infra/envs/dev`, `infra/modules/cost-killswitch` | spend reaching the budget (with Azure's billing delay) |

## Cost

Designed to run at about **$0/month** on a Pay-As-You-Go subscription:

| Resource | Why it's (nearly) free |
|---|---|
| Container Apps, Consumption | scales to zero; idle apps don't bill, and light traffic stays inside the monthly free grant |
| Log Analytics | 30-day retention is included; a 0.1 GB/day cap stops a log storm |
| Key Vault (Standard) | billed per 10,000 operations; this app makes a handful |
| Storage (Terraform state) | a few KB |
| VNet, NSGs, Azure Policy, budget, action group | free |
| Azure Automation (kill switch) | the first 500 job minutes a month are free; the runbook only runs if the budget is spent |
| Neon Postgres | free tier |
| ghcr.io, GitHub Actions | free for public repos |

`enable_private_endpoint = true` adds hourly charges for the private endpoint and the VNet-integrated
environment. The budget alert fires at 50% actual spend and at 100% forecasted spend, so a
mistake shows up before the money is gone. Pay-As-You-Go has no hard spending limit, so at 100%
actual spend a [cost kill switch](docs/decisions.md#cost-kill-switch) disables the frontend's ingress.

## Setup

Prerequisites: `az` (logged in as Owner of the subscription), Terraform ≥ 1.17, `gh`.

1. **Bootstrap** (resource groups, state storage, provider registration):
   `infra/bootstrap/bootstrap.sh` (or `bootstrap.ps1`).
2. **GitHub → Azure identity**: follow [infra/bootstrap/identity/README.md](infra/bootstrap/identity/README.md).
   This step is run locally: CI must never be able to create identities.
3. **Infrastructure without the apps** (they need images that don't exist yet). Use `-target` so only the dependencies are created:
   ```bash
   cd infra/envs/dev
   terraform init -backend-config=backend.hcl
   export TF_VAR_secrets_officer_object_id=$(az ad signed-in-user show --query id -o tsv)
   export TF_VAR_budget_alert_email=you@example.com
   terraform apply -target=module.network -target=module.observability -target=module.keyvault \
     -target=azurerm_resource_group_policy_assignment.allowed_locations \
     -target=azurerm_resource_group_policy_assignment.require_project_tag \
     -target=azurerm_resource_group_policy_assignment.deny_public_storage \
     -target=azurerm_consumption_budget_resource_group.this \
     -target=module.app.azurerm_user_assigned_identity.app \
     -target=module.app.azurerm_role_assignment.kv_secrets_user \
     -target=module.app.azurerm_container_app_environment.this \
     -target=module.app.azurerm_monitor_diagnostic_setting.cae
   ```
   The environment can sit in "Waiting" for up to ~30 minutes on first creation.
4. **Secrets**: you set them yourself, and they're never written to a file or shell history:
   ```bash
   read -rs DB && az keyvault secret set --vault-name <kv> -n database-url --value "$DB" -o none; unset DB
   read -rs JWT && az keyvault secret set --vault-name <kv> -n jwt-secret --value "$JWT" -o none; unset JWT
   ```
   Use Neon's **direct** (not pooled) connection string with `sslmode=verify-full`: sqlx migrations
   take an advisory lock, and the pooled endpoint breaks it. For the JWT secret, `openssl rand -base64 48` works.
5. **GitHub**:
   - Create the `production` environment with yourself as the required reviewer, limited to `main`.
   - Set the variables from step 2, plus `SECRETS_OFFICER_OBJECT_ID`, and the secret `BUDGET_ALERT_EMAIL`.
   - Create the ruleset (see SECURITY.md).
6. **First deploy**:
   - Push to `main` (before the ruleset exists, or through a PR).
   - When `publish` finishes, make both ghcr packages **public**, so Container Apps can pull them without registry credentials.
   - Then approve the `deploy` job.

Local development: `podman compose up` (or `docker compose`) starts Postgres, the backend and the frontend on
http://localhost:8080. With podman, build with `--format docker` so the images keep their `HEALTHCHECK`.

## Teardown

See [docs/runbook-teardown.md](docs/runbook-teardown.md).

## Repository layout

```
backend/            Axum API, sqlx migrations, Containerfile (distroless)
frontend/           Yew/WASM app, nginx template, Containerfile (nginx-unprivileged)
infra/bootstrap/    one-time, run by a human: RGs, state storage, OIDC identities
infra/modules/      network, observability, keyvault, app
infra/envs/dev/     the environment CI plans and applies; Azure Policy; budget
.github/            workflow, Dependabot, helper scripts
docs/               decisions, teardown runbook
```
