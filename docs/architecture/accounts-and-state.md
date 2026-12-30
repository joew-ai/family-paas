# Accounts and Terraform state

Family-PaaS uses four account roles:

- **Management account:** AWS Organizations, consolidated billing, budgets,
  and IAM Identity Center governance. It should not host application workloads.
- **Platform account:** central Terraform state, one state role per tenant, and
  the shared `heywegner.com` Route 53 parent zone with one DNS delegation role
  per tenant.
- **Person-workload account:** all applications owned by one person tenant,
  including any Route 53 hosted zone delegated to that tenant.
- **Shared-services account:** household appliances that are not one person's
  applications. It does not hold platform state or person-owned applications.

Each tenant state role can access only keys beneath `tenants/<tenant>/`.
Bootstrap state uses `tenants/<tenant>/bootstrap/terraform.tfstate`; application
state uses `tenants/<tenant>/apps/<app>/<environment>/terraform.tfstate`. The
platform DNS root keeps its state in the central bucket at
`platform/domains/terraform.tfstate`.

State uses S3 encryption, versioning, public-access blocking, and native S3
lockfiles. Apps receive non-secret platform values through configuration and do
not read the platform's full state with `terraform_remote_state`.

AWS account isolation prevents tenants from enumerating another tenant's
private resources. It does not hide public hostnames, certificates, or internet
applications.
