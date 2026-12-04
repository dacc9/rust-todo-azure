# Runbook: teardown

Idle cost is already close to $0 (the apps scale to zero), so this runbook is for **ending** the
project, not for saving money between demos. Do the steps in order: the Terraform state lives in
the storage account that is deleted last.

You need: `az login` as Owner of the subscription, Terraform ≥ 1.17, `gh`.

## 1. Stop the pipeline

Otherwise a merge or a Dependabot PR could recreate what you're deleting.

```bash
gh workflow disable ci-cd.yml
```

## 2. Destroy the environment

```bash
cd infra/envs/dev
terraform init -backend-config=backend.hcl
export TF_VAR_secrets_officer_object_id=$(az ad signed-in-user show --query id -o tsv)
read -rs TF_VAR_budget_alert_email && export TF_VAR_budget_alert_email   # any value works for destroy
terraform destroy    # review: container apps, environment, Key Vault, Log Analytics, VNet, policies, budget
```

**Key Vault:**
- It is soft-deleted, not gone. Purge protection keeps it for 7 days, and nobody can purge it early. That's the point of purge protection.
- A soft-deleted vault costs nothing.
- Its name is derived from the resource group ID. If you rebuild in the same resource group within those 7 days, recover the vault instead of creating it:
  `az keyvault recover --name <kv-name>`, then `terraform import`.

## 3. Destroy the GitHub → Azure identities

```bash
cd ../../bootstrap/identity
terraform init -backend-config=../../envs/dev/backend.hcl
terraform destroy    # 2 app registrations + service principals, role assignments, custom roles, the kill switch identity
```

Deleted app registrations sit in Entra's "Deleted applications" for 30 days. They have no credentials
and can't sign in, so it's fine to leave them.

## 4. Delete the resource groups

The bootstrap script created both, so Terraform doesn't own them. The state account is deleted last,
because steps 2–3 read their state from it.

```bash
az group delete -n rg-rusttodo-dev --yes
az group delete -n rg-rusttodo-tfstate --yes   # Terraform state: no way back after this
```

## 5. Outside Azure

**GitHub:**
- **Packages:** delete `rust-todo-azure/backend` and `rust-todo-azure/frontend` in each package's settings.
- **Settings:** delete the `production` environment, the variables, the `BUDGET_ALERT_EMAIL` secret and, if you want, the ruleset.
- **Or keep the repo:** archive it (`gh repo archive dacc9/rust-todo-azure`). That keeps the code and history as a read-only portfolio entry.

**Neon:** delete the project in the Neon console. This deletes the data.

## 6. Verify

```bash
az group list --tag project=portfolio -o table                    # expect: empty
az resource list --tag project=portfolio -o table                 # expect: empty
az ad app list --display-name gh-rust-todo-azure --query '[].displayName' -o tsv   # expect: empty
az keyvault list-deleted --query '[].name' -o tsv                 # the vault, until its 7 days pass
```

Check **Cost Management → Cost analysis** a day or two later. Usage is reported with a delay, so a
small charge for the last day is normal.

## If the cost kill switch fired

The budget reached $5 of actual spend, and the runbook disabled the frontend's ingress. You'll
have the budget email; the public URL returns 404.

1. **Find out why** before turning the app back on: **Cost Management → Cost analysis**, grouped by resource.
2. **Check the run:** Automation account `aa-rusttodo-dev` → Jobs, or
   `az automation job list -g rg-rusttodo-dev --automation-account-name aa-rusttodo-dev -o table`.
3. **Resume** (same URL as before):
   ```bash
   az containerapp ingress enable -g rg-rusttodo-dev -n frontend --type external --target-port 8080 --transport auto
   ```
   A deploy also re-enables it, because Terraform defines the ingress.

The budget resets on the 1st of the month. If you resume before then and costs keep coming, the
switch won't fire again that month: Azure sends each budget notification once per period.

## Moving to another subscription or tenant

The subscription is in a university tenant, so access can end. To move:
1. Run this teardown.
2. Then run [Setup](../README.md#setup) against the new subscription.

Nothing is tied to the old tenant except IDs, and those come from Terraform outputs and GitHub variables.
In particular, the federated subjects depend on the **GitHub** repo, not on Azure, so they stay valid.
