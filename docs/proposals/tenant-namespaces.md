# Tenant namespaces under an owner-controlled domain (1-pager)

**Status:** discussion draft for
[josephwegner/family-paas#2](https://github.com/josephwegner/family-paas/issues/2);
nothing here is implemented. It covers only the family-paas change. The sites
service, its shared wildcard-hosting module and its control plane stay in the
app repo and in `joe_workload`.

## Why

Agents publishing many tiny sites need many hostnames (`<slug>.sites.<parent>`).
A record per host, with a human per change, does not scale, and today's docs
only describe one hand-made hostname per app. The platform-level piece is small:
**the domain owner can grant a tenant a namespace under a parent domain the
owner controls.**

"DNS stays external and tenants get no DNS permissions" is about who owns the
parent zone and the record path. It need not stop a tenant from publishing a
wildcard host in a namespace it was given. The first tenant to ask is not
special; it is allocation row number one.

## Approach: family-paas owns a policy, not DNS

Family-paas still creates no hosted zones, holds no DNS-provider token, and
grants no DNS permissions. Three small changes:

1. **Spec and docs: "tenant namespaces".** A new OpenSpec change
   `add-tenant-subdomain-namespaces` and a "Tenant namespaces" section in
   `docs/architecture/dns-and-certificates.md` recording:
   - **Form A — wildcard hostname** (default, zero AWS DNS): the owner adds one
     `*.<label>.<parent>` record at the external provider plus the ACM
     validation CNAME(s); tenant Terraform never touches DNS; no extra cost.
   - **Form B — delegated subdomain zone**: the owner adds one NS record for a
     Route 53 zone in the tenant's workload account; the tenant owns and
     manages it with its own credentials; about $0.50/month; a one-way handoff —
     the parent owner can only revoke it by removing the NS record.
   - **Allocation table** (parent, namespace, tenant, form, date, reservations)
     kept by the domain owner in the same doc. No app-specific name or rule
     enters family-paas.
   - **Wildcards are a variant of the existing custom-domain workflow**
     (`domain_name = "*.sites.example.com"`: wildcard ACM certificate in
     `us-east-1`, single-label CloudFront wildcard alias). The hosting pattern
     itself stays app-side.
2. **Workload permission set: add two generic service families** to
   `WorkloadServices` in `terraform/management/main.tf`:
   - `kms:*` — `jev-mcp` already creates an `aws_kms_key`, which works today
     only because applies run under broader credentials.
   - `scheduler:*` — EventBridge Scheduler; Terraform's schedule reuses the
     existing `iam:PassRole`.
   - **No Route 53.** `CreateHostedZone` and `ListHostedZones*` have no resource
     type (they must be granted on `*`), and `ChangeResourceRecordSets` can only
     be scoped by a zone ID that does not exist before bootstrap and names one
     account's live resource. Nothing after bootstrap touches Route 53, so
     bootstrap stays an operator action under privileged credentials and "no
     Route 53 in workload permission sets" stays literally true. Add `events:*`
     only when a module uses EventBridge rules.
   - `identity-and-authorization.md` lists the service families the set covers
     and how to ask for a new one, and records that the set is a guardrail, not
     the boundary: with `iam:PassRole`, `lambda:*` and role management a tenant
     can already run code as an admin role in its own account, so the account
     is the real boundary.
3. **Cost notes** in `docs/architecture/costs-and-budgets.md`: delegated zone
   about $0.50/month; ACM certificates are free but the validation record must
   persist for renewal; a customer-managed KMS key is about $1/month. The
   organization budget only notifies and there is no per-account cap, so
   agent-driven services need app-level quotas; the platform does not add one.

No new Terraform modules, CLI commands, scripts, tenants, accounts, platform
state, or platform-managed DNS.

## How it is exposed to tenants

- **Docs are the interface:** the namespace section, the OpenSpec change, the
  workload-permission service list, and the cost lines.
- **Request path:** a tenant asks the domain owner for `<label>.<parent>`; the
  owner approves, records it, and makes one provider record change — a wildcard
  hostname or an NS delegation.
- **Tenant work:** for Form A, add the wildcard domain to the app's existing
  Terraform and enable the CloudFront alias once ACM is issued. For Form B, one
  bootstrap apply creates the zone and its validation record; afterwards the
  tenant manages records in its own account.
- **Permissions:** KMS and EventBridge Scheduler work in any tenant account
  without asking; DNS does not, in either form.

## Not in this change

A `wildcard-site-hosting` module, MCP server, expiry sweep, access gate, or
human-approval credential model (app repo, `joe_workload`); any Route 53
permission, hosted zone, cross-account DNS role, or DNS-provider token held by
the platform; a new tenant or account (`shared-services` is for household
appliances and its operator permission set cannot run this Terraform); service
control policies, per-account budgets, or permission boundaries.

## Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| **Wrong parent domain.** The issue says `heywegner.com`; the docs and live DNS say `joewegner.com` (NS at Cloudflare; `weather.joewegner.com` is an existing CloudFront alias). `heywegner.com` has no NS/SOA records and Verisign RDAP returns 404. | Confirm the parent before writing docs; keep the spec generic (`<label>.<parent>`); the concrete name lives only in the allocation table. Note the parent is at Cloudflare, not Route 53. |
| **Namespace collisions.** `sites` is the first label many tenants may want. | Owner approval per label; one allocation table; only the owner writes parent-level records. |
| **Delegation is a one-way handoff** (the parent owner loses visibility of records in the zone). | Document it; Form A is the default when in-account records are not needed; removing the NS record is the only parent-level lever. |
| **"Zone-scoped" Route 53 permissions are not real** for create/list, and a zone-ID restriction hard-codes one live resource in the management root. | No Route 53 in the permission set; privileged operator bootstrap; a separate bootstrap operator permission set later if Identity Center needs one. |
| **Zone and certificate lifecycle.** Re-creating a zone changes its NS records; ACM renewal needs the validation CNAME to persist. | Keep zone, validation record and certificate in one stack with `prevent_destroy`; verify with `dig NS`; never recreate the zone casually. |
| **Permission-set growth.** The set is already wide and each app adds a service family. | Add only generic families (KMS, Scheduler), list them in the identity doc, record that the account is the boundary; a permissions boundary is a later option. |
| **Costs without a hard cap; public discovery.** | Document the zone and KMS costs and require app-level quotas; the existing privacy note already covers public DNS/CT discoverability. |

## Open questions

1. Which parent domain: `joewegner.com` (existing) or a new `heywegner.com`?
2. Default form: A (wildcard record) or B (delegated zone)? B is only needed when
   a tenant wants self-managed records or Terraform-managed renewals.
3. Namespace convention: service-named (`sites.<parent>`) or tenant-named
   (`<tenant>.<parent>`)?
4. One `WorkloadServices` list (recommended) or a per-capability map?
