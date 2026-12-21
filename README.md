# Azure landing zone

Design and infrastructure as code for a small Azure landing zone. The first
pilot verifies HCP Terraform access in one non-production resource group.

- [Pilot bootstrap design and runbook](docs/pilot-bootstrap.md)
- [Pilot foundation design (Phase 1)](docs/pilot-foundation-design.md)
- [Architecture decision records](docs/adr/)
- [Tag-only Terraform smoke test](terraform/pilot-smoke/)
- [Landing zone design and pilot plan](https://github.com/erritum-poc-ai/landing-zone-azure/issues/1)

This repository is not an apply approval. GitHub Actions runs offline Terraform
formatting, validation, and mocked tests only, with no Azure or HCP credentials.
No GitHub workflow deploys to Azure. Do not publish tenant details, credentials,
variable values, state, plan output, or operational inventory here.
