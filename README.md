# Azure landing zone

Design and infrastructure as code for a small Azure landing zone. The first
pilot verifies HCP Terraform access in one non-production resource group.

- [Pilot bootstrap design and runbook](docs/pilot-bootstrap.md)
- [Tag-only Terraform smoke test](terraform/pilot-smoke/)
- [Landing zone design and pilot plan](https://github.com/erritum-poc-ai/landing-zone-azure/issues/1)

This repository is not an apply approval. No GitHub workflow deploys to Azure.
Do not publish tenant details, credentials, variable values, state, plan output,
or operational inventory here.
