# Self-service tenant namespaces under `heywegner.com` (1-pager)

**Status:** implemented in the repository (`terraform/domains`, management
permission-set updates, OpenSpec and architecture docs) for
[josephwegner/family-paas#2](https://github.com/josephwegner/family-paas/issues/2);
updated 2026-12-30. Decisions: `heywegner.com` is the shared family-paas domain,
hosted in `joe-platform`; `joewegner.com` stays external (Cloudflare) and is
Joe's tenant only; tenants claim subdomains without the admin; no Lambda or
other claim service — a cross-account Route 53 role; tenants may `CREATE`,
`UPSERT` and `DELETE` NS delegations, and cross-tenant clobbering is accepted.
The live `terraform/domains` apply against `joe-platform` remains an operator
step (confirm the parent zone and registrar NS first).

## The model

- **Parent zone `heywegner.com` — platform-owned** (`joe-platform`, Route 53).
  It holds the zone itself and NS delegation records for claimed tenant
  namespaces; nothing else. Never app or per-site records.
- **Claimed namespace `<label>.heywegner.com` — tenant-owned.** One NS record in
  the parent zone delegates it to a hosted zone in the tenant's workload
  account. Everything under it (`*.label.heywegner.com`, ACM validation,
  wildcards) is the tenant's.
- **Per site: no DNS, no ACM, no alias change.** `<slug>.sites.heywegner.com` is
  covered by the `*.sites.heywegner.com` wildcard record and wildcard ACM
  certificate in the tenant's zone; the edge (viewer-request CloudFront Function
  + KeyValueStore slug map) routes the host to `/sites/<slug>/…` on S3, or to
  the compute origin for compute sites. The MCP control plane needs no Route 53
  permission.
- **`joewegner.com`** is unchanged: external, Joe's tenant only.

## How a tenant claims a namespace: a Route 53 role, no service

Route 53 has no resource policies, so cross-account access to the parent zone is
an IAM role in `joe-platform` that tenant accounts assume. No Lambda, no claims
table.

A **`terraform/domains` root** in `joe-platform` (`platform_account_id` check;
state in the central state bucket, not local):

- `data "aws_route53_zone" "heywegner"` (name `heywegner.com`, not private) —
  data source only; Terraform never creates, replaces or deletes the zone;
- **one role per tenant**, `family-paas-<tenant>-dns`, trusted to that tenant's
  workload account (the account is the isolation boundary; this also works today
  with switch-role sessions while Identity Center is off — the tenant operator
  permission set gets `sts:AssumeRole` on the role ARN once it is on, through
  the existing `platform_role_arns` list);
- the role's policy:
  - `route53:ChangeResourceRecordSets` on
    `arn:aws:route53:::hostedzone/<heywegner zone id>` with
    - `ForAllValues:StringLike` `route53:ChangeResourceRecordSetsNormalizedRecordNames = ["*.heywegner.com"]`
    - `ForAllValues:StringEquals` `route53:ChangeResourceRecordSetsRecordTypes = ["NS"]`
    - `ForAllValues:StringEquals` `route53:ChangeResourceRecordSetsActions = ["CREATE", "UPSERT", "DELETE"]`
  - `route53:ListResourceRecordSets` on that zone and `route53:GetChange` on
    `change/*` (to wait for INSYNC);
  - an explicit `Deny` on the reserved names the platform owns (e.g.
    `www.heywegner.com`, `api.heywegner.com`): names can hold record sets of
    several types, so the name pattern alone would let a tenant NS record sit
    next to a platform A record. Everything else is intentionally shared and
    first-come.
- outputs: the role ARNs and the parent zone ID.

**Tenant flow, no admin:**

1. create a hosted zone `<label>.heywegner.com` in its own workload account
   (Route 53 hosted-zone and record actions are in the workload permission set,
   account-scoped) and read the four name servers;
2. assume `family-paas-<tenant>-dns` (profile, or a Terraform provider alias in
   the same stack) and write the delegation record in the parent zone:
   `<label>.heywegner.com`, type `NS`, TTL 172800, those four name servers.
   Terraform's `aws_route53_record` handles the whole lifecycle — new records
   use `CREATE`, updates use `UPSERT`, destroy uses `DELETE` — or use one
   `aws route53 change-resource-record-sets` batch;
3. add its own records in its own zone: `*.label.heywegner.com` alias to the
   CloudFront distribution, ACM validation CNAME (`us-east-1`), etc.

Consequences of allowing `CREATE`, `UPSERT` and `DELETE`:

- Full self-service lifecycle: a tenant can claim a label, re-delegate it after
  rebuilding its child zone (new name servers, `UPSERT`), and release it by
  deleting the record.
- **Any tenant can also overwrite or delete another tenant's delegation.** That
  is accepted: this platform has a handful of users, all family, and
  `heywegner.com` domains are for one-off/test apps. Residual safeguards: a
  per-tenant role name so CloudTrail in `joe-platform` shows who made the change;
  the reserved-name `Deny` keeps platform-owned names out of reach; the operator
  can restore a delegation from the child zone's current name servers.
- IAM cannot express "one label": `*.heywegner.com` also matches
  `a.b.heywegner.com`. Harmless (a delegated label shadows parent-zone records
  under it, and anything pre-created under a label is taken over when the label
  is claimed); keep a single-label convention in the docs.
- The parent zone is partly outside Terraform: platform records are
  Terraform-managed, tenant delegations are written by the tenants' roles.
  Terraform never declares tenant records, so there is no state conflict; import
  one if it ever becomes platform-managed.
- What the role still cannot do: no hosted-zone mutation (cannot create or
  delete zones — not even the parent), no A/CNAME/TXT/MX records, no apex
  changes, no other zone; the zone's contents are public DNS anyway. A tenant
  creates and owns its zone in its own account, not here.
- Cost: no claim service. Each claimed namespace is one hosted zone in the
  tenant account (~$0.50/month); the parent zone is ~$0.50/month (already paid);
  a customer-managed KMS key is ~$1/month.

## Fits the sites service (`sites.heywegner.com`)

- Joe's tenant claims `sites` once, as part of the sites stack: create the
  `sites.heywegner.com` hosted zone in `joe_workload` and write its NS delegation
  record in `heywegner.com` through the `family-paas-joe-dns` role (a second
  provider alias in the same Terraform; the record depends on the child zone's
  name servers). Destroying the stack deletes the delegation record before the
  zone, releasing the label.
- Inside `sites.heywegner.com` (all in `joe_workload`): `*.sites.heywegner.com`
  A/AAAA alias to the single shared CloudFront distribution; a wildcard ACM
  certificate for `*.sites.heywegner.com` in `us-east-1` with its validation
  CNAME in the zone; `mcp.sites.heywegner.com` is covered by the same wildcard
  record and certificate and routed at the edge to the control-plane origin (no
  separate record unless an API Gateway custom domain is chosen).
- Per site `<slug>.sites.heywegner.com`: nothing in DNS or ACM; edge slug map +
  S3 prefix (+ compute origin later). The MCP/agent role gets no Route 53
  permission and cannot assume the DNS role; only the tenant operator session
  uses it (the provider alias runs under the operator's credentials, not the
  MCP role).
- Order: zone and NS delegation → ACM validation and issue → enable the
  CloudFront alias. Costs: two zones (`heywegner.com` exists, `sites.heywegner.com`
  ~$0.50/month), ACM free, KMS key ~$1/month, the rest free tier.
- Preconditions to confirm before the platform change and the sites build:
  `heywegner.com` hosted zone actually exists in `joe-platform` and the
  registrar NS point at it (public DoH and Verisign RDAP still show NXDOMAIN/404
  for `heywegner.com` from here); whether `sites` is claimable by Joe (first) or
  reserved; and that the issue's `sites.joewegner.com` is a typo for
  `sites.heywegner.com`.

## What changes in family-paas

1. **Docs and spec: two DNS cases.**
   - *External provider*: `joewegner.com` at Cloudflare, Joe's tenant only,
     unchanged — owner-mediated per-host records and manual ACM validation.
   - *Platform Route 53 domain*: `heywegner.com` in `joe-platform`; tenants add
     NS delegations under `*.heywegner.com` through their
     `family-paas-<tenant>-dns` role; tenant-owned zones in workload accounts;
     wildcard record and certificate once per namespace; no per-site records.
   - Amend `external-dns-publication` in the multi-account OpenSpec ("SHALL NOT
     create Route 53 hosted zones or grant tenant DNS permissions"): the platform
     never creates per-app or per-site records; tenants may manage NS delegations
     under the platform domain through the scoped role; tenant zones live in (and
     are managed from) the tenant's own account.
   - Wildcard hosting, MCP, expiry and approval stay in the app repo.
2. **`terraform/domains` root** in `joe-platform`: parent zone data source,
   per-tenant DNS roles and reserved-name `Deny`, state in the central bucket.
3. **Workload permission set** (`terraform/management/main.tf`): add Route 53
   hosted-zone and record actions (tenant's own account), `kms:*` (`jev-mcp`
   already needs it), `scheduler:*`; add each DNS role ARN to
   `platform_role_arns`. `route53domains:*` is not needed.
   `identity-and-authorization.md` lists the service families and records that
   the account, not the policy, is the boundary.
4. **Costs** (`costs-and-budgets.md`): parent zone ~$0.50/month, per claimed
   namespace ~$0.50/month, ACM free but the validation record must persist, KMS
   key ~$1/month, no claim service cost. The organization budget only notifies,
   so agent-driven services need app-level quotas.

No new modules beyond the `domains` root, no CLI or service, no per-site DNS,
nothing sites-specific.

## How it is exposed to tenants

- Docs (two-case DNS model, the role ARN, the parent zone ID, the record shape,
  reserved labels) plus the role in `platform_role_arns`. Role ARN and zone ID
  are handed over with the state bucket and state role.
- A tenant claims, updates or releases `<label>.heywegner.com` with normal AWS
  credentials: create its zone, assume the role, write or delete the NS record,
  then manage its own zone. No admin step.
- Agents: the MCP/agent roles get no Route 53 and cannot assume the DNS role
  unless the tenant deliberately grants it in its own account.

## Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| **Cross-tenant clobbering.** Any tenant can `UPSERT`/`DELETE` any NS delegation under `heywegner.com`. | Accepted for this domain (few family users, one-off/test apps). Per-tenant roles give CloudTrail attribution; reserved-name `Deny` protects platform names; operator can restore a delegation from the child zone's name servers. |
| **First-come claims and typos.** | Check the zone (`ListResourceRecordSets`/`dig`) before claiming; operator can delete or reassign a label. |
| **Reserved names via another record type.** | Explicit `Deny` list in the `domains` root, kept in sync with platform-owned records. |
| **Role assumption.** | One role per tenant trusting that tenant's workload account only; the account is the isolation boundary, and per-tenant role names give CloudTrail attribution; no role, no DNS change. |
| **Deeper-than-one-label claims** (`a.b.heywegner.com`). | Single-label convention; harmless because a delegated label shadows parent records under it. |
| **Parent zone lifecycle.** Losing or replacing the zone changes registrar NS and breaks the domain. | Data-source reference only; `domains` state in the versioned central bucket; record zone ID and name servers. |
| **Zone verification.** Public DoH/RDAP still show NXDOMAIN/404 for `heywegner.com` from here. | Confirm the registered name, `joe-platform` zone and registrar NS before wiring. |
| **Bootstrap ordering.** ACM validation needs the delegation live. | Child zone → NS delegation → ACM validation → wildcard alias. |
| **Wildcard limits; agent boundary; public discovery.** | `*.label.heywegner.com` is one label and not the apex; no DNS for agents; wildcard hosts are public in DNS and Certificate Transparency. |

## Open questions

1. Reserved labels on the shared domain (`www`, `api`, `admin`, `mail`, …)? Is
   `sites` Joe's to claim first or platform-reserved?
2. Issue point 3 said `sites.joewegner.com` — read as `sites.heywegner.com`?
3. Confirm the `heywegner.com` hosted zone in `joe-platform` and its registrar
   NS before the platform change and the sites build.
