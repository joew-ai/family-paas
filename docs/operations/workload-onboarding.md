# Workload onboarding

This workflow is for person-workload accounts. Household appliances use
[shared-services onboarding](shared-services-onboarding.md).

## Platform-operator steps

1. Create or register the workload account in the management root.
2. Create the tenant's IAM Identity Center user and MFA policy.
3. Assign a tenant-specific permission set to only that workload account.
4. Add the workload principal to the platform tenant registry.
5. Apply the platform root to create the tenant state role.
6. Add that exact state role ARN to the tenant's permission set. If the tenant
   will claim a `heywegner.com` namespace, also apply `terraform/domains` and
   add the tenant's `family-paas-<tenant>-dns` role ARN to `platform_role_arns`
   in the management root.
7. Give the tenant the portal URL, region, account ID, tenant ID, state bucket,
   state role ARN, and, when using the shared domain, the parent zone ID and
   DNS delegation role ARN.

## Tenant steps

Configure a named profile:

```bash
aws configure sso
aws sso login --profile <TENANT_PROFILE>
aws sts get-caller-identity --profile <TENANT_PROFILE>
```

Confirm the returned account matches the workload account supplied by the
operator. Then clone Family-PaaS and run:

```bash
npm run bootstrap:workload -- \
  <TENANT_ID> \
  <WORKLOAD_ACCOUNT_ID> \
  <TENANT_PROFILE> \
  <STATE_BUCKET> \
  <STATE_ROLE_ARN>
```

The command verifies account identity, initializes tenant-scoped remote state,
shows a saved plan, requires typing `yes`, applies the workload deployment
bucket, and removes the temporary plan.

To use the shared `heywegner.com` domain, create a hosted zone in the workload
account and delegate it through the tenant's DNS role; see
[DNS and certificates](../architecture/dns-and-certificates.md#claiming-re-delegating-and-releasing-a-namespace).
No platform-admin action is needed for each claim, update, or release.

Do not create IAM users or long-lived access keys.
