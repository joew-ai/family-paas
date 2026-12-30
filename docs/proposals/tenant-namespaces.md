# Self-service tenant namespaces under `heywegner.com` (1-pager)

**Status:** implemented in the repository for
[josephwegner/family-paas#2](https://github.com/josephwegner/family-paas/issues/2).
The live `terraform/domains` apply against `joe-platform` remains an operator
step after confirming the parent hosted zone and registrar NS records.

**Normative references:**

- [DNS and certificates](../architecture/dns-and-certificates.md)
- [external-dns-publication OpenSpec](../../openspec/changes/add-multi-account-tenancy/specs/external-dns-publication/spec.md)
- [Costs and budgets](../architecture/costs-and-budgets.md)
- [Identity and authorization](../architecture/identity-and-authorization.md)

## Decisions

- `heywegner.com` is the shared Family-PaaS domain in `joe-platform`.
  `joewegner.com` stays external (Cloudflare) and is Joe's tenant only.
- The `heywegner.com` parent zone is platform-owned and referenced by data
  source only. It holds NS delegations for claimed namespaces, never
  application or per-site records.
- Tenants claim, re-delegate, and release namespaces without an admin through
  per-tenant `family-paas-<tenant>-dns` roles in `joe-platform`. Each role is
  trusted to that tenant's workload account and allows NS changes under
  `*.heywegner.com` (`CREATE`, `UPSERT`, `DELETE`) plus read helpers. Explicit
  denies protect platform-reserved names and multi-label names
  (`*.*.heywegner.com`), keeping claims single-label. There is no Lambda,
  DynamoDB table, or other claim service; the parent zone is the registry.
  Cross-tenant single-label delegation changes are accepted.
- Delegated zones live in the tenant's workload account. One wildcard record
  and wildcard ACM certificate per namespace cover application hosts without
  per-site DNS, ACM, or alias changes. Agent/MCP roles get no Route 53
  permissions and cannot assume the delegation role unless deliberately
  granted.
- The workload permission set adds account-scoped Route 53 hosted-zone and
  record actions, `kms:*`, and `scheduler:*`; each tenant's delegation role ARN
  is passed through `platform_role_arns`. This broadening from issue #2's
  initial no-Route-53 default is intentional: the workload account is the
  isolation boundary and the shared parent zone is reachable only through the
  scoped delegation role.
- Costs: the parent zone and each claimed namespace zone are about
  $0.50/month; public ACM certificates are free if validation records persist;
  customer-managed KMS keys are about $1/month; there is no claim service.
  The organization budget only notifies, so agent-driven services need
  application-level quotas and cleanup.

## Implementation

- Platform DNS root and delegation roles: `terraform/domains`
- Workload permission set and `platform_role_arns` handoff:
  `terraform/management`
- Normative documentation and spec: links above

## Still open

1. Confirm the reserved-label list (defaults to `www`, `api`, `admin`, `mail`;
   is `sites` Joe's to claim first or platform-reserved?).
2. Confirm the `heywegner.com` hosted zone in `joe-platform` and that the
   registrar's NS records point at it before applying.
