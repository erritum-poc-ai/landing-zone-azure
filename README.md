# Azure landing zone

Design and infrastructure as code for a small Azure landing zone. The first
pilot verifies HCP Terraform access in one non-production resource group.

- [Pilot bootstrap design and runbook](docs/pilot-bootstrap.md)
- [Pilot foundation design (Phase 1)](docs/pilot-foundation-design.md)
- [Architecture decision records](docs/adr/)
- [Automated testing and security checks](docs/security-testing.md)
- [Tag-only Terraform smoke test](terraform/pilot-smoke/)
- [Pilot management group Terraform root](terraform/governance/)
- [Landing zone design and pilot plan](https://github.com/erritum-poc-ai/landing-zone-azure/issues/1)

This repository is not an apply approval. GitHub Actions runs source checks,
mocked Terraform tests, and static security scans without Azure or HCP
credentials. Scheduled failures open a generic issue for review. No GitHub
workflow deploys to Azure. Do not publish tenant details, credentials,
variable values, state, plan output, or operational inventory here.
