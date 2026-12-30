# Self-service tenant namespaces under `heywegner.com` (1-pager)

**Status:** discussion draft for
[josephwegner/family-paas#2](https://github.com/josephwegner/family-paas/issues/2),
updated after the owner's answers (2026-12-30): the `heywegner.com` hosted zone
is in `joe-platform` and is the shared family-paas domain; `joewegner.com` stays
external (Cloudflare) and is used only by Joe's tenant; tenants must be able to
claim subdomains without the platform admin. Nothing here is implemented, and
only the family-paas change is in scope.

## The model

- **Parent zone `heywegner.com` — platform-owned** (`joe-platform`, Route 53).
  It holds the zone itself, one NS delegation per claimed tenant namespace, and
  nothing else. It never holds app or per-site records.
- **Claimed namespace `<label>.heywegner.com` — tenant-owned.** The tenant claims
  a label; the claim is recorded and one NS record in the parent zone delegates
  `<label>.heywegner.com` to a hosted zone in the tenant's workload account.
  Everything under it (`*.label.heywegner.com`, ACM validation, wildcards) is the
  tenant's.
- **Per site: no DNS, no ACM, no alias change.** For the sites service,
  `<slug>.sites.heywegner.com` is covered by the `*.sites.heywegner.com`
  wildcard record and wildcard ACM certificate in the tenant zone; the edge
  (viewer-request CloudFront Function + KeyValueStore slug map) routes the host
  to `/sites/<slug>/…` on S3, or to the compute origin for compute sites. The
  MCP control plane needs no Route 53 permission.
- **`joewegner.com`** is unchanged: external, Joe's tenant only, no platform
  involvement.

## How a tenant claims a namespace (recommended: claim function)

An admin-applied delegation map does not meet "claim without the admin", so
family-paas runs the smallest thing that does: a namespace-claim function in
`joe-platform`.

1. The tenant creates a hosted zone for `<label>.heywegner.com` in its own
   workload account (Route 53 in the tenant permission set) and reads its four
   name servers.
2. The tenant runs `npm run namespace:claim -- <label> --name-servers ns-…,ns-…`,
   a `packages/deploy` command signed with the tenant's AWS credentials.
3. The function validates the label (single lowercase DNS label, not reserved),
   records the claim in a DynamoDB table (conditional put — first come, first
   served), writes the NS record `<label>.heywegner.com` in the parent zone,
   waits for INSYNC, and returns the namespace.
4. The tenant's app Terraform then creates records in its own zone:
   `*.label.heywegner.com` alias to CloudFront, ACM validation CNAME in
   `us-east-1`, and so on.
5. `namespace:update` (new name servers after a zone rebuild) and
   `namespace:release` are allowed only to the owning tenant; `namespace:list`
   shows taken labels (they are public DNS anyway).

Platform side:

- A `terraform/domains` root applied in `joe-platform`, state in the central
  state bucket (not local): the parent zone referenced by **data source** (never
  created, replaced or deleted by Terraform), a claims DynamoDB table, one
  Lambda, an IAM-authenticated Function URL (`AWS_IAM`; the payload carries the
  caller's account and ARN, mapped to a tenant through the tenant registry), and
  the function's role — the only writer to the parent zone.
- That role can only `ChangeResourceRecordSets` on the `heywegner.com` hosted
  zone, with conditions on record names (`*.heywegner.com`), record types (`NS`)
  and actions (`CREATE`, `UPSERT`, `DELETE`) via
  `route53:ChangeResourceRecordSetsNormalizedRecordNames`, `…RecordTypes` and
  `…Actions`. It cannot write A, CNAME, TXT or MX records, cannot touch the apex,
  and cannot touch another zone. Single-label and reserved-name checks live in
  the handler because IAM cannot express them.
- Reserved labels (e.g. `www`, `api`, `admin`, `mail`) live in config; the
  platform's own records stay outside the claim path.
- The Function URL's resource policy allows only the tenant workload accounts;
  the tenant permission set gains `lambda:InvokeFunctionUrl` on that function.
  Identity Center is off today, so callers are switch-role sessions for now; once
  it is on, the tenant SSO role is the caller.

**Leaner alternative (Shape B):** skip the claim function and delegate one
namespace per tenant at onboarding (`joe.heywegner.com`, `scott.heywegner.com`)
— a fixed row in a small `terraform/domains` map applied once with the account
and state-role onboarding. Tenants then self-serve every subdomain below it,
with no new runtime service and no first-come claims, but the URLs carry the
tenant label (`sites.joe.heywegner.com`, `schoolapp.scott.heywegner.com`).

**Recommendation:** if first-level names like `schoolapp.heywegner.com` without
admin are the requirement, build the claim function — one Lambda, one table, one
function URL, one scoped role, one CLI command. A namespace-claim endpoint is
tenancy plumbing, not an app platform, so it does not blur the slim-platform
line. Shape B is the fallback if `schoolapp.scott.heywegner.com` is acceptable.

## What else changes in family-paas

1. **Docs and spec: two DNS cases.**
   - *External provider*: `joewegner.com` at Cloudflare, Joe's tenant only,
     unchanged — owner-mediated per-host records and manual ACM validation.
   - *Platform Route 53 domain*: `heywegner.com` in `joe-platform`;
     self-service namespace claims (or per-tenant namespaces); tenant-owned zones
     in workload accounts; wildcard record and certificate once per namespace;
     no per-site records; tenants get no permissions on the parent zone.
   - The claims table is the allocation record; a docs table mirrors it.
   - Amend `external-dns-publication` in the multi-account OpenSpec ("SHALL NOT
     create Route 53 hosted zones or grant tenant DNS permissions"): the platform
     never creates per-app or per-site records, tenants have no permissions on
     platform zones, and tenants manage zones delegated to their own account.
   - Wildcard hosting, MCP, expiry and approval stay in the app repo.
2. **Workload permission set** (`terraform/management/main.tf`): Route 53
   hosted-zone and record actions (tenant's own account), `kms:*` (`jev-mcp`
   already needs it), `scheduler:*` (EventBridge Scheduler), and, with Shape A,
   `lambda:InvokeFunctionUrl` on the claim function. `route53domains:*` is not
   needed. `identity-and-authorization.md` lists the service families and records
   that the account, not the policy, is the boundary.
3. **Costs** (`costs-and-budgets.md`): parent zone about $0.50/month (already
   paid); each claimed namespace about $0.50/month (one hosted zone in the tenant
   account); ACM free but the validation record must persist; KMS key about
   $1/month; claim function and table about $0. The organization budget only
   notifies, so agent-driven services need app-level quotas.

No new modules beyond the `domains` root, no CLI commands beyond the namespace
ones, no per-site DNS, no cross-account DNS roles, nothing sites-specific.

## How it is exposed to tenants

- Docs (the two-case DNS model, claim rules, reserved labels, service-family
  list) and the claim CLI. The Function URL is handed over with the tenant's
  state bucket and role.
- A tenant claims `<label>.heywegner.com` with its own AWS credentials, creates
  its zone records itself, and never touches the parent zone. No step needs the
  admin.
- Agents: the MCP/agent role gets no Route 53 and no claim permission; namespace
  claims are an operator action (agents hold no AWS credentials).

## Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| **First-come claims.** Someone can claim `sites` or `schoolapp` before you; typos are permanent until released. | `namespace:list` before claiming; reserved list; owner-only release; documented admin break-glass force-release; social resolution for a household. |
| **Claim and DNS split-brain.** DynamoDB put succeeds, Route 53 write fails (or vice versa). | Conditional put, then the DNS write, then wait for INSYNC; on failure delete the claim or mark it pending and let the owner retry (idempotent by owner). |
| **Reserved and platform names.** IAM name conditions cover every one-or-more-label name under `heywegner.com`. | Single-label and reserved checks in the handler; platform records denied to the claim role or kept out of it. |
| **Parent zone lifecycle.** Losing or replacing the zone changes the registrar NS set and breaks the domain. | Data-source reference only; DNS root state in the versioned central bucket; record zone ID and name servers. |
| **Tenant child-zone recreation** changes its name servers and breaks the delegation. | `namespace:update` for the owner; `prevent_destroy` on the tenant zone; re-claim documented. |
| **Bootstrap ordering.** ACM validation needs the delegation live. | Child zone → claim/NS delegation → ACM validation → wildcard alias. |
| **Wildcard limits.** `*.label.heywegner.com` covers one label, not the apex; a wildcard alias occupies that namespace for one distribution. | App-level reserved slugs; anything else gets a specific record in the tenant zone. |
| **Agents and DNS.** | MCP role has no Route 53 and no claim invoke permission. |
| **Zone verification.** Public DoH and RDAP still show NXDOMAIN/404 for `heywegner.com` from here. | Confirm the registered name, `joe-platform` zone, and registrar NS before wiring. |
| **Permission-set growth; public discovery.** | Generic families only, documented, account is the boundary; wildcard hosts are public in DNS and Certificate Transparency. |

## Open questions

1. Shape A (claim function — `schoolapp.heywegner.com`) or Shape B (per-tenant
   namespace at onboarding — `schoolapp.scott.heywegner.com`)? Or A for
   first-level claims with B as the default namespace?
2. Confirm the zone: `heywegner.com` hosted zone in `joe-platform`, registrar NS
   pointed at it.
3. Your point 3 said `sites.joewegner.com` — read as `sites.heywegner.com`? If
   `sites.joewegner.com`, that is your external domain and needs nothing from
   family-paas.
4. Reserved labels on the shared domain (`www`, `api`, `admin`, `mail`, …)? Is
   `sites` yours to claim first, or platform-reserved?
5. With Shape A, may a tenant's own automation (e.g. the sites MCP role) claim
   namespaces, or only tenant operator credentials?
