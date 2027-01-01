# Reusable workload baseline module (`workload-baseline`)

Shared Terraform module implementing the golden onboarding contract from
[docs/archetype-role-profiles.md](../../docs/archetype-role-profiles.md) and
[issue #64](https://github.com/erritum-poc-ai/landing-zone-azure/issues/64).

## What it standardizes

- **All 7 required tags** (`owner`, `environment`, `cost-centre`,
  `data-classification`, `org`, `repo`, `managed-by`), rejecting reserved Azure
  prefixes (`azure`, `microsoft`, `windows`).
- **Region & exception rules:** `australiaeast` default; narrow `eastasia`
  control-plane exception strictly for `static-web`.
- **Archetypes (`var.archetype`):**
  - `static-web`: tagged resource group + Free-tier Azure Static Web App (`eastasia`).
  - `worker`: tagged resource group + private-only, Entra-only Storage Account
    + ARM-normalized Blob diagnostic settings (3 logs + `Transaction` enabled +
    `Capacity` disabled, zero false drift).
  - `api-container`: tagged baseline resource group (ready to compose with
    Container Apps behind Entra sign-in; zero always-on cost).
- **Safety:** `enable_resources` defaults to `false` so offline root checks
  manage nothing; every created resource sets `prevent_destroy = true`.

## Usage in an app repo (`infra/<env>/main.tf`)

Pin by an immutable commit SHA or release tag (never a floating branch):

```hcl
module "workload" {
  source = "git::https://github.com/erritum-poc-ai/landing-zone-azure.git//terraform/workload-baseline?ref=<commit-sha>"

  enable_resources        = true
  repo                    = "my-app"
  environment             = "dev"
  archetype               = "static-web"
  subscription_id         = var.subscription_id
  owner_tag               = var.owner_tag
  cost_centre_tag         = "cc-my-app"
  data_classification_tag = "public"
}
```

### Worker diagnostics

Before updating the module pin, pass both `log_analytics_workspace_id` and
`approved_log_workspace_ids` to the module. The latter is a sensitive object
with `workload` and `platform` ARM IDs from the applied management outputs.
Use a platform-controlled variable set with enforced precedence and restrict
changes to the calling module. The requested ID must equal the workload ID.
Other archetypes can omit both inputs when logging is disabled.

## Local checks (no Azure credentials)

```sh
terraform -chdir=terraform/workload-baseline fmt -check -recursive
terraform -chdir=terraform/workload-baseline init -backend=false -input=false -lockfile=readonly
terraform -chdir=terraform/workload-baseline validate
terraform -chdir=terraform/workload-baseline test
tflint --chdir=terraform/workload-baseline
```
