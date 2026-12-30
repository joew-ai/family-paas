# Self-service tenant namespaces under `heywegner.com` (1-pager)

**Status:** discussion draft for
[josephwegner/family-paas#2](https://github.com/josephwegner/family-paas/issues/2).
Updated 2026-12-30: the parent zone is `heywegner.com` in `joe-platform` and is
the shared family-paas domain; `joewegner.com` stays external (Cloudflare) and is
Joe's tenant only; tenants claim subdomains without the platform admin. **The
Lambda claim service is dropped** — the self-service mechanism is a Route 53 IAM
role each tenant workload account can assume. Nothing here is implemented.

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

- A **`terraform/domains` root** in `joe-platform` (with a `platform_account_id`
  check and state in the central state bucket, not local):
  - `data "aws_route53_zone" "heywegner"` (name `heywegner.com`, not private) —
    data source only; Terraform never creates, replaces or deletes the zone;
  - **one role per tenant**, e.g. `family-paas-<tenant>-dns`, trusted to that
    tenant's workload principal (the same principal that assumes its state role;
    no other tenant can assume it);
  - the role's policy:
    - `route53:ChangeResourceRecordSets` on
      `arn:aws:route53:::hostedzone/<heywegner zone id>` with conditions
      `ForAllValues:StringLike` on
      `route53:ChangeResourceRecordSetsNormalizedRecordNames = ["*.heywegner.com"]`,
      `ForAllValues:StringEquals` on
      `route53:ChangeResourceRecordSetsRecordTypes = ["NS"]` and on
      `route53:ChangeResourceRecordSetsActions = ["CREATE"]`;
    - read helpers: `route53:ListResourceRecordSets` on that zone and
      `route53:GetChange` on `arn:aws:route53:::change/*` (to wait for INSYNC);
    - an explicit `Deny` on the reserved names (e.g. `www.heywegner.com`,
      `api.heywegner.com`): a name can hold record sets of several types, so the
      name pattern alone does not block a tenant NS record next to a platform A
      record.
  - outputs: role ARNs and the parent zone ID.
- **`terraform/management`**: add each DNS role ARN to the tenant's existing
  `platform_role_arns` list; the `TenantPlatformRoles` statement already lets the
  tenant permission set assume what is in that list.
- **Tenant flow, no admin:**
  1. create a hosted zone `schoolapp.heywegner.com` in its own workload account
     (Route 53 hosted-zone/record actions are in the workload permission set,
     account-scoped) and read the four name servers;
  2. assume `family-paas-<tenant>-dns` (profile or a Terraform provider alias)
     and `CREATE` one record in the parent zone: `schoolapp.heywegner.com`,
     type `NS`, TTL 172800, the four name servers. A plain `aws_route53_record`
     works — the provider uses `CREATE` for new records when `allow_overwrite`
     is false (updates use `UPSERT`, destroy uses `DELETE`; the role allows
     neither), or use one `aws route53 change-resource-record-sets` batch with
     `"Action": "CREATE"`;
  3. add its own records in its own zone: `*.schoolapp.heywegner.com` alias to
     the CloudFront distribution, ACM validation CNAME (`us-east-1`), etc.;
  4. taken labels are visible through `ListResourceRecordSets` or `dig` — the
     parent zone is its own registry.

What that gives, and what it cannot:

- Claims are first-come and atomic: `CREATE` fails if an NS record for the name
  already exists, so two tenants cannot claim the same label.
- **Tenants cannot update or delete a delegation — not even their own.** This is
  the cost of removing the service: Route 53 record sets cannot be tagged, so
  IAM cannot tell whose claim a record is; letting tenants `UPSERT`/`DELETE`
  under `*.heywegner.com` would let one tenant overwrite or delete another
  tenant's delegation. Re-delegation (new name servers after rebuilding a zone)
  and release are operator actions in `joe-platform`.
- If tenants should also be able to update and delete their own delegation, the
  clean variant is one exact name per tenant (e.g. `joe.heywegner.com`): the
  role condition can then be that exact name with `CREATE`/`UPSERT`/`DELETE`
  allowed. That brings back the tenant label in URLs.
- IAM cannot express "one label": `*.heywegner.com` also matches
  `a.b.heywegner.com`, so a tenant could create an NS record at a deeper name.
  It is harmless (records under a delegated label in the parent zone are
  shadowed by the child zone; anything pre-created under a label is taken over
  when the label is claimed). Keep a single-label convention in the docs.
- The parent zone is partly outside Terraform: platform records are
  Terraform-managed, tenant NS delegations are written by the tenants' role.
  Terraform never declares them, so there is no state conflict; import one if it
  ever becomes platform-managed.
- Blast radius of a tenant role: add NS delegations under `heywegner.com`, read
  that zone, wait for a change. It cannot write A/CNAME/TXT/MX, touch the apex,
  modify or delete an existing record, or reach any other zone; the zone's
  contents are public DNS anyway.
- Cost: no Lambda/DynamoDB. Each claimed namespace is one hosted zone in the
  tenant account (~$0.50/month); the parent zone is ~$0.50/month (already paid);
  a customer-managed KMS key is ~$1/month.

## What changes in family-paas

1. **Docs and spec: two DNS cases.**
   - *External provider*: `joewegner.com` at Cloudflare, Joe's tenant only,
     unchanged — owner-mediated per-host records and manual ACM validation.
   - *Platform Route 53 domain*: `heywegner.com` in `joe-platform`; namespaces
     claimed by tenants with the `family-paas-<tenant>-dns` role (NS delegation,
     create-only); tenant-owned zones in workload accounts; wildcard record and
     certificate once per namespace; no per-site records; tenants have no
     permissions in the parent zone beyond that role.
   - Amend `external-dns-publication` in the multi-account OpenSpec ("SHALL NOT
     create Route 53 hosted zones or grant tenant DNS permissions"): the platform
     never creates per-app or per-site records; tenants only add NS delegations
     for their own namespaces through the scoped role; tenant zones live in (and
     are managed from) the tenant's own account.
   - Wildcard hosting, MCP, expiry and approval stay in the app repo.
2. **`terraform/domains` root** in `joe-platform`: parent zone data source,
   per-tenant DNS writer roles and reserved-name list; state in the central
   bucket. (If you prefer less IAM surface for the first slice: no roles at all,
   the operator creates the `sites` NS record by hand — but that is admin per
   claim.)
3. **Workload permission set** (`terraform/management/main.tf`): add Route 53
   hosted-zone and record actions (tenant's own account), `kms:*` (`jev-mcp`
   already needs it), `scheduler:*` (EventBridge Scheduler); add the DNS role
   ARN to `platform_role_arns`. `route53domains:*` is not needed.
   `identity-and-authorization.md` lists the service families and records that
   the account, not the policy, is the boundary.
4. **Costs** (`costs-and-budgets.md`): parent zone ~$0.50/month, per claimed
   namespace ~$0.50/month, ACM free but validation record must persist, KMS key
   ~$1/month, no claim service cost. The organization budget only notifies, so
   agent-driven services need app-level quotas.

No new modules beyond the `domains` root, no CLI or service, no per-site DNS, no
cross-account DNS role beyond the scoped NS writer, nothing sites-specific.

## How it is exposed to tenants

- Docs (two-case DNS model, the role ARN, the parent zone ID, the one-record
  shape, reserved labels) plus the role in `platform_role_arns`. The role ARN and
  zone ID are handed over with the state bucket and state role.
- A tenant claims `<label>.heywegner.com` with normal AWS credentials: create
  its zone, assume the role, `CREATE` the NS record, then manage its own zone.
  No admin step.
- Agents: the MCP/agent role gets no Route 53 and cannot assume the DNS role
  unless the tenant deliberately grants it in its own account.

## Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| **First-come claims.** Someone can claim `sites` or `schoolapp` before you; typos stick. | `ListResourceRecordSets`/`dig` before claiming; reserved-name `Deny`; operator deletes or re-delegates in `joe-platform`. |
| **No self-service update or release.** Rebuilding a child zone changes its name servers. | Operator re-delegates (`UPSERT`) or deletes; `prevent_destroy` on the tenant zone; or use the exact-name per-tenant namespace variant if self-service lifecycle matters. |
| **Reserved names via another record type.** A tenant NS record could sit beside a platform A record at the same name. | Explicit `Deny` for reserved names; keep the list in the `domains` root. |
| **Role assumption.** | One role per tenant, trusting only that tenant's workload principal; CloudTrail in `joe-platform` attributes the tenant; no role, no claim. |
| **Deeper-than-one-label claims** (`a.b.heywegner.com`). | Documented single-label convention; harmless because a delegated label shadows parent records under it. |
| **Parent zone lifecycle.** Losing or replacing the zone changes registrar NS and breaks the domain. | Data-source reference only; `domains` state in the versioned central bucket; record zone ID and name servers. |
| **Zone verification.** Public DoH and RDAP still show NXDOMAIN/404 for `heywegner.com` from here. | Confirm the registered name, `joe-platform` zone and registrar NS before wiring. |
| **Bootstrap ordering.** ACM validation needs the delegation live. | Child zone → NS delegation → ACM validation → wildcard alias. |
| **Wildcard limits; agent boundary; public discovery.** | As before: `*.label.heywegner.com` is one label and not the apex; no DNS for agents; wildcard hosts are public in DNS and Certificate Transparency. |

## Open questions

1. OK with create-only delegations (release and re-delegation are operator
   actions), or do tenants need self-service update/delete (which implies the
   exact-name per-tenant namespace, `joe.heywegner.com`)?
2. Reserved labels on the shared domain (`www`, `api`, `admin`, `mail`, …)? Is
   `sites` yours to claim first, or platform-reserved?
3. Your point 3 said `sites.joewegner.com` — read as `sites.heywegner.com`?
4. Confirm the `heywegner.com` hosted zone in `joe-platform` and its registrar
   NS.
