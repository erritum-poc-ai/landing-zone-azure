> Historical procedure. The bootstrap test is retired. Do not replay these steps. See [the retirement notes](../terraform/tag-smoke/README.md).

# Azure platform bootstrap

Names below are illustrative. Use the original deployment records for historical IDs.

## Design

Prove short-lived Azure authentication, least-privilege execution, and manual
apply approval before deploying a landing zone. The test uses one existing
non-production subscription and one dedicated, empty resource group,
`rg-azure-platform-bootstrap`, in Australia East (`australiaeast`). An authorized
operator creates the group separately. HCP Terraform adds and then removes only
the temporary smoke-test tag (value `hcp-terraform`) using the Azure Tags API. The Terraform
root does not manage the group's lifecycle, other tags, or child resources.

```mermaid
flowchart LR
  GitHub["GitHub: reviewed main commit"] --> HCP["HCP Terraform: azure-platform / tag-smoke"]
  HCP -->|plan OIDC| Plan["Entra plan identity: read only"]
  HCP -->|approved apply OIDC| Apply["Entra apply identity: read and tag write"]
  Plan --> RG["Dedicated Australia East resource group"]
  Apply --> RG
```

This is narrower than a full deployment: no subscription moves, management groups,
policy assignments, virtual networks, or paid monitoring. A VM or network
resource would demonstrate a broader deployment but add permissions and cost
questions that are not needed to test this workflow. The full landing zone can
use Azure Verified Modules after those design decisions are reviewed. Where
Microsoft and Google guidance differ, follow Microsoft.

## Prerequisites and approval gates

- The platform owner confirms the subscription, region, group name, and scope;
  reviews inherited policy and access; and approves the one-time bootstrap
  separately. Do not reuse an existing group or an existing tag key.
- An Entra administrator or authorized application owner can create two
  single-tenant app registrations and their service principals. An Azure RBAC
  administrator can define and assign scoped roles. Subscription ownership does
  not by itself grant all Entra or billing permissions.
- The HCP owner can create a separate `azure-platform` project in the existing
  organization and restrict access to the workspace, state, and run logs. Check
  HCP plan/billing and state or log residency requirements independently of the
  Azure location. Do not publish those details in the repository.
- Access changes and first apply are separate approvals. A merge permits a plan
  from the trusted branch, not a deploy. No apply can be approved on behalf of
  the owner merely because a PR merged or validation passed.

## Bootstrap after approval

1. Confirm the active subscription and create the dedicated resource group in
   `australiaeast`. Verify the group has no child resources and the reserved tag
   is absent. Do not register providers for this test.
2. Create the HCP project `azure-platform` and a dedicated workspace `tag-smoke`.
   Use remote execution and state, the `terraform/tag-smoke` working directory,
   the reviewed Terraform version, and the protected `main` branch. Limit the
   GitHub connection to the intended repository. Disable automatic speculative
   PR plans for this credentialed workspace and leave **auto-apply off**. Do not
   manually submit fork or unreviewed branch code to the workspace. Restrict who
   can edit variables, queue runs, approve applies, and download state.
3. Create separate Entra applications and service principals for plan and apply.
   Give each application a single federated credential for its phase. Use issuer
   `https://app.terraform.io`, audience `api://AzureADTokenExchange`, and the
   exact case-sensitive subject for its phase:

   ```text
   organization:<HCP_ORG>:project:azure-platform:workspace:tag-smoke:run_phase:plan
   organization:<HCP_ORG>:project:azure-platform:workspace:tag-smoke:run_phase:apply
   ```

   Use the actual project/workspace names in HCP if they differ. Do not create
   client secrets or use an organization-wide subject or shared variable set.
4. At the bootstrap resource group only, grant the plan principal read-only access
   (Reader). For the apply principal, use a custom role for
   `Microsoft.Resources/subscriptions/resourceGroups/read`,
   `Microsoft.Resources/tags/read`, and `Microsoft.Resources/tags/write`.
   Verify these operations against the Azure Tags API and the current role
   definitions before assigning the role. A `PATCH` with operation `Delete`
   removes the specified tag using the tag **write** permission; it does not
   delete the tags resource. Do not grant group deletion, subscription-wide
   Contributor, role administration, or provider registration. If an operation
   is blocked, confirm the denied action and scope before proposing a change.
5. Enter the following only in the HCP workspace. Do not add these values to
   GitHub secrets, committed `.tfvars`, or issue comments.

   | HCP category | Key | Value |
   | --- | --- | --- |
   | Environment | `TFC_AZURE_PROVIDER_AUTH` | `true` |
   | Environment | `TFC_AZURE_PLAN_CLIENT_ID` | Plan application's client ID |
   | Environment | `TFC_AZURE_APPLY_CLIENT_ID` | Apply application's client ID |
   | Environment | `ARM_TENANT_ID` | Approved Entra tenant ID |
   | Terraform | `subscription_id` | Approved Azure subscription ID; mark sensitive |
   | Terraform | `tag_operation` | `Merge` for the first test; `Delete` for cleanup |

   Use HashiCorp's default audience, not a second authentication mechanism. Keep
   the subscription input and the scope used for role assignment in sync. A
   sensitive flag is not a replacement for access controls on state and logs.

## Validate and clean up

- From a reviewed commit, queue a plan for `Merge`. Verify it targets only the
  `Microsoft.Resources/tags/default` endpoint at the expected group and sets only
  the temporary smoke-test tag with value `hcp-terraform`. Azure rejects tag names beginning with
  `microsoft`, `azure`, or `windows`. Verify the plan principal has no write
  role and the apply principal has no off-scope role for the deployment. Review the
  plan and verify the commit before approving the apply separately.
- Verify in Azure that the expected tag appears and that existing tags did not
  change. Confirm the run phases used the expected identities from available
  audit evidence. Store private identifiers, run logs, and scope evidence only in
  approved private locations.
- For cleanup, set `tag_operation` to `Delete`, queue a fresh plan, and obtain
  separate approval. Verify only the smoke-test tag disappears. The Terraform
  resource represents a one-shot action, not continuously reconciled tag state;
  do not use `terraform destroy` to remove the tag. If Azure and the plan disagree,
  stop and inspect the live tag before queueing another action.
- After verification, archive the workspace or retain it with explicit approval.
  Remove temporary role assignments and federated credentials when no
  longer needed. Delete the resource group only after verifying it is still empty
  and obtaining separate approval. This is not a full landing zone rollout.

## Offline checks

Run the following from the repository root. Terraform downloads the pinned
provider during initialization. Tests mock Azure and do not need HCP or Azure
credentials; do not run a real local plan or apply.

```sh
terraform -chdir=terraform/tag-smoke fmt -check -recursive
terraform -chdir=terraform/tag-smoke init -backend=false -input=false
terraform -chdir=terraform/tag-smoke validate
terraform -chdir=terraform/tag-smoke test
```

## References

- [Microsoft Cloud Adoption Framework: Azure landing zone](https://learn.microsoft.com/en-us/azure/cloud-adoption-framework/ready/landing-zone/)
- [Microsoft: Update tags at scope](https://learn.microsoft.com/en-us/rest/api/resources/tags/update-at-scope?view=rest-resources-2021-04-01)
- [HashiCorp: HCP Terraform dynamic Azure credentials](https://developer.hashicorp.com/terraform/cloud-docs/dynamic-provider-credentials/azure-configuration)
