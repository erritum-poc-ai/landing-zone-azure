# Retired workload verification workspace

The smoke deployment was removed and its identities retired. This root keeps the
empty HCP workspace, input checks, null outputs and backup history. It contains
no providers or resources. Setting `enable_workload_smoke=true` fails validation.

Before adopting this root verify that state and outputs are empty and that the
plan has no changes. Stop if any object remains. Never apply a removal plan
as part of this transition. After adoption set `TFC_AZURE_PROVIDER_AUTH=false`
only here, retain the masked IDs and repeat the empty plan. Exclude this
workspace from new Entra trusts while it remains retired.

The [standalone example](../workload-smoke-example/) retains the original
lifecycle protections and mocked tests. A future test needs a separate review
and new identity verification. Do not repoint this workspace or reuse stale IDs.
