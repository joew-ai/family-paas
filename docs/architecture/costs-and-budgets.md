# Costs and budgets

AWS Organizations uses consolidated billing. The payer can attribute usage by
linked member account without giving tenants access to organization-wide
billing data.

The management Terraform root creates one configurable monthly budget with
actual-cost and forecast-cost notifications. An actual threshold reports spend
already recorded; a forecast threshold reports AWS's estimate for the month.
Both can be delayed and neither is a hard spending cap.

Choose amounts, percentages, and recipients for the deployment rather than
copying values from historical records. Per-account budgets or budget actions
can be added when stronger cost controls are needed.

## DNS, certificates, and keys

- Route 53 hosted zones cost about $0.50/month each. The shared `heywegner.com`
  parent zone in the platform account is billed once and already exists. Each
  claimed tenant namespace (for example `sites.heywegner.com`) is a separate
  hosted zone in the tenant's workload account at about $0.50/month.
- Public ACM certificates, including wildcard certificates, are free but their
  DNS validation record must persist so automatic renewal continues.
- A customer-managed KMS key (for example the OAuth signing key created by
  `jev-mcp`) costs about $1/month plus request charges. AWS-managed keys have no
  monthly fee.
- Tenant namespace claiming is a scoped IAM role, not a service: there is no
  Lambda, DynamoDB table, or other claim-service cost, and no per-site DNS
  record, distribution, certificate, or API Gateway is created when the
  namespace uses one wildcard record and a shared distribution.

AWS Organizations and service control policies have no separate service fee.
Service control policies can add preventive guardrails, but they do not replace
workload-account isolation and can create operational lockout risk if deployed
without testing.

The organization budget only notifies. Agent-driven services that create
resources automatically (such as a site hosting service) need application-level
quotas, expiry, and cleanup to bound spend.
