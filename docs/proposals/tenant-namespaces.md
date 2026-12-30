# Tenant namespaces under a platform-owned Route 53 domain (1-pager)

**Status:** discussion draft for
[josephwegner/family-paas#2](https://github.com/josephwegner/family-paas/issues/2),
revised after the owner correction (2026-12-30): `heywegner.com` is registered
in Route 53 and owned by the platform infra account; `joewegner.com` is the
existing external-DNS domain. Nothing here is implemented and only the
family-paas change is in scope.

## The model: two DNS levels, two owners

Goal: the `mcp.sites.heywegner.com` service can create, update and delete sites
at `<slug>.sites.heywegner.com` and route them to the right origin, without
per-site DNS work and without agents holding DNS permissions.

- **Parent zone `heywegner.com` — platform-owned** (platform infra account,
  Route 53). It holds the zone itself and one NS delegation per allocated tenant
  namespace; nothing else (later, maybe a platform-owned apex or `www`). It
  never holds app or per-site records.
- **Delegated namespace zone `sites.heywegner.com` — tenant-owned**
  (`joe_workload`, tenant Terraform). It holds the wildcard `*.sites.heywegner.com`
  alias to the shared CloudFront distribution and the DNS-validation record for
  the `us-east-1` wildcard ACM certificate. Created once at bootstrap.
- **Per site (`<slug>`): no DNS, no ACM, no alias change.**
  `<slug>.sites.heywegner.com` is covered by the wildcard record and
  certificate; the edge (viewer-request CloudFront Function plus a KeyValueStore
  slug map) rewrites the host to `/sites/<slug>/…` on the S3 origin, or to the
  compute origin for compute sites. The MCP control plane needs no Route 53
  permission.
- **Allocation:** one NS record per namespace in the parent zone, driven by a
  small delegation map and recorded in a docs table. `sites` is allocation row
  one; the platform does not bake the label in.

## What changes in family-paas

1. **Docs and spec: rewrite the DNS model.** `docs/architecture/dns-and-certificates.md`
   gets two explicit cases:
   - *External provider* (`joewegner.com` at Cloudflare): unchanged —
     owner-mediated per-host records and manual ACM validation CNAMEs.
   - *Platform Route 53 parent zone* (`heywegner.com`): platform-owned parent
     zone; namespaces delegated with NS records; tenant-owned subdomain zone in
     the tenant's workload account; wildcard record and certificate created once
     in that zone; no per-site records; tenants have no permissions on the
     parent zone.
   - An allocation table (parent, namespace, tenant, child-zone name servers,
     date).
   - Amend `external-dns-publication` in the multi-account OpenSpec (or add a
     follow-on OpenSpec change): its "SHALL NOT create Route 53 hosted zones or
     grant tenant DNS permissions" no longer describes a platform-owned parent
     zone or tenant-account DNS. Restate it as: the platform never creates
     per-app or per-site records, tenants have no permissions on platform zones,
     and tenants manage zones delegated to their own account.
   - Wildcard hosting, MCP, expiry and approval stay in the app repo.
2. **A small platform DNS root: `terraform/domains`.** Applied with
   platform-account credentials; remote state in the central state bucket (not
   local). It:
   - references the existing `heywegner.com` zone with a data source — the zone
     is a pre-existing operator/registrar asset and Terraform must never create,
     replace or delete it;
   - holds a delegation map, for example
     `{ sites = { tenant = "joe", name_servers = ["ns-…", …] } }`, producing one
     NS record per namespace in the parent zone (validated: four name servers,
     no duplicate label);
   - does nothing else. Applying it is how a namespace is created or revoked.
   - If you would rather not manage delegations in Terraform yet, the smaller
     fallback is an operator-managed parent zone plus the docs table only.
3. **Workload permission set: generic additions** in
   `terraform/management/main.tf`:
   - Route 53 hosted-zone and record actions, so a tenant's Terraform can create
     and manage its delegated zone in its own account. This is account-scoped
     now: the parent zone and the delegations live in the platform account and
     are unreachable from a tenant account. (IAM cannot scope create/list to one
     zone; the account is the scope.)
   - `kms:*` — `jev-mcp` already creates a key, which works today only because
     applies run under broader sessions.
   - `scheduler:*` — EventBridge Scheduler; Terraform's schedule reuses the
     existing `iam:PassRole`.
   - `route53domains:*` is not needed. Update
     `identity-and-authorization.md` with the service-family list and the
     guardrail-not-boundary note: with `iam:PassRole`, `lambda:*` and role
     management a tenant can already act with full in-account permissions.
4. **Costs** in `costs-and-budgets.md`: parent zone about $0.50/month (already
   paid); each delegated namespace about $0.50/month; ACM certificates are free
   but their validation record must persist for renewal; a customer-managed KMS
   key is about $1/month; no per-site records or distributions. The organization
   budget only notifies and there is no per-account cap, so agent-driven
   services need app-level quotas.

No new modules, CLI commands, scripts, tenants or accounts beyond the DNS root;
no per-site DNS; no cross-account DNS roles; nothing sites-specific.

## How it is exposed to tenants

- **Docs and the delegation map are the interface:** the two-case DNS model, the
  allocation table, the service-family list, and one `delegations` entry per
  namespace in the platform root.
- **Flow:** a tenant asks the owner for `<label>.<parent>` → the tenant's app
  Terraform creates the child zone in its own account and outputs its name
  servers → the owner records the allocation and adds a `delegations` entry →
  the platform-root apply writes the NS record → the tenant adds the ACM
  validation record, wildcard alias and CloudFront alias (the same two-phase
  custom-domain pattern as today).
- **Permissions:** the tenant can manage zones in its own account and use KMS
  and EventBridge Scheduler; it cannot change the parent zone or delegations.
  The agent-facing MCP role gets no Route 53 permission at all.
- **Per site:** nothing in DNS; create, update and delete are app-side (S3
  prefix, edge map, metadata).

## Not in this change

The wildcard-hosting module, MCP server/control plane, expiry sweep, access
gate, approval credentials, per-site records or targets, domain registration,
DNSSEC, or a migration of `joewegner.com`.

## Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| **Parent zone lifecycle.** Losing or replacing the zone changes the registrar NS set and breaks the whole domain. | Reference the zone with a data source (never manage or replace it); keep the DNS root's state in the versioned central bucket; record the zone ID and name servers. |
| **Wrong account or unconfirmed delegation.** "Platform infra account" is not a role in the repo today, and public DoH/RDAP currently return NXDOMAIN/404 for `heywegner.com`. | First step: confirm the registered name, the account holding the zone, and that the registrar NS point at that zone. Put the DNS root in that account, or name the account in the model. |
| **Namespace collisions and one-way delegation.** | Owner approval per label; one delegation map and one docs table; inside a delegated zone the tenant is authoritative. |
| **Child-zone recreation** changes its name servers and breaks the delegation. | `prevent_destroy` on the child zone; document re-delegation; the platform NS record is the only parent-side lever. |
| **Bootstrap ordering.** ACM validation needs the delegation live first. | Documented order: child zone → NS delegation → ACM validation → wildcard alias; keep the validation record. |
| **Wildcard limits.** `*.sites.heywegner.com` covers one label, not the apex; a wildcard alias occupies that namespace for one distribution. | App-level reserved slugs; a host that needs something else gets a specific record in the child zone. |
| **Agents and DNS.** | The MCP role gets no Route 53; per-site work never touches DNS. If per-site records are ever wanted, that is a new decision with a scoped app role. |
| **Costs without a hard cap.** | Documented zone and KMS costs; app-level quotas; a per-account budget remains a later option. |
| **Permission-set growth.** | Only generic families (Route 53 in the own account, KMS, Scheduler); documented; the account is the boundary. |
| **Public discovery.** | Unchanged: wildcard hosts are in DNS and Certificate Transparency. |

## Open questions

1. Which account holds the registered domain and the `heywegner.com` hosted
   zone — the repo's `joe-platform`, or a separate platform infra account? Does
   that account join the family-paas model, or does the DNS root simply get
   applied there?
2. Can you confirm the parent name and registrar setup? Public DoH and Verisign
   RDAP currently return NXDOMAIN/404 for `heywegner.com` (`joewegner.com` is at
   Cloudflare).
3. Manage delegations in a family-paas DNS root (recommended), or keep the
   parent zone operator-managed with docs only?
4. Confirm the wildcard shape (one `*.sites.heywegner.com` record and
   certificate plus a shared distribution; per-site work is the edge map), not
   per-site DNS records or targets?
5. Does `heywegner.com` replace `joewegner.com` in family-paas docs, or do both
   coexist?
