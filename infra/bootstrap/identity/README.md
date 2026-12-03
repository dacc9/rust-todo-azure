# GitHub → Azure identity (OIDC)

Run once, locally, with your own `az login` (needs Owner on the subscription and the right to
create app registrations). CI never runs this: an identity that can create identities or grant
itself roles would undo every other control.

```bash
cd infra/bootstrap/identity
terraform init -backend-config=../../envs/dev/backend.hcl
terraform apply            # review the plan first
terraform output -raw gh_variable_commands
```

## What it creates

| Identity | Federated credential subject | Roles (all scoped as narrowly as possible) |
|---|---|---|
| `gh-rust-todo-azure-plan` | `<subject prefix>:ref:refs/heads/main`<br>`<subject prefix>:pull_request` | Reader + `listSecrets` on the app RG; Storage Blob Data Reader on the state container |
| `gh-rust-todo-azure-deploy` | `<subject prefix>:environment:production` | Contributor, Resource Policy Contributor, RBAC Administrator *limited by condition to the two Key Vault secret roles* on the app RG; Storage Blob Data Contributor on the state container |

No client secrets exist. GitHub mints a short-lived OIDC token per job; Entra only accepts it if the
issuer and subject match a credential above.

## GitHub variables (not secrets)

Create the `production` environment first (Settings → Environments, add yourself as required
reviewer), then run the commands from `terraform output -raw gh_variable_commands`:

| Variable | Scope | Value |
|---|---|---|
| `AZURE_TENANT_ID` | repository | Entra tenant ID |
| `AZURE_SUBSCRIPTION_ID` | repository | subscription ID |
| `AZURE_CLIENT_ID` | repository | **plan** app's client ID |
| `AZURE_CLIENT_ID` | `production` environment | **deploy** app's client ID (overrides the repo value) |

Same variable name at two scopes: workflows always use `vars.AZURE_CLIENT_ID`, and a job only
gets the deploy identity if it runs in the `production` environment, after approval.

These are IDs, not credentials: without a GitHub-signed token for this repo they're useless,
which is why they're variables (visible in logs) rather than secrets.
