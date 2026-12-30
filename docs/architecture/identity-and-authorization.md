# Identity and authorization

Operators authenticate through IAM Identity Center with MFA-backed,
short-lived sessions. Each person tenant is assigned to only its workload
account and may assume only platform roles listed for that tenant
(`platform_role_arns`), normally its state role and, when it claims a
`heywegner.com` namespace, its `family-paas-<tenant>-dns` delegation role.

Workload permissions are a service-family guardrail, not the isolation
boundary; the AWS account is the boundary. The workload permission set covers
the service families used by Family-PaaS modules:

- certificate, API Gateway, CloudFront, CloudWatch, DynamoDB, Lambda, and logs
  operations;
- S3, including deployment and application buckets;
- Route 53 hosted-zone and record operations, which can only affect zones in
  the tenant's own workload account (the shared parent zone is in the platform
  account and is reachable only through the scoped DNS delegation role);
- KMS, including customer-managed keys such as application OAuth signing keys;
- EventBridge Scheduler (`scheduler:*`); EventBridge rules (`events:*`) are not
  granted until a module needs them;
- SNS topic creation and tagging (`sns:CreateTopic`, `sns:TagResource`) in the
  workload account, without publishing or subscription access;
- IAM role management and `iam:PassRole` needed for Lambda execution roles.

Permissions exclude organization administration, account administration,
consolidated billing, and arbitrary cross-account role assumption. Because the
set includes `iam:PassRole`, `lambda:*`, and role management, a tenant can
already operate with broad in-account permissions; adding KMS, Scheduler, and
Route 53 does not change that. Request new service families through the
platform owner rather than unrestricted `AdministratorAccess`.

Household-appliance operators use a separate
`FamilyPaas-SharedSvc-Operator` permission set in `shared-services`. Assignment
is explicit and does not add shared-services access to a person's normal
workload permission set. The operator set may assume only the shared-services
platform state role.

The shared `heywegner.com` parent zone is platform-owned. Tenants have no
permissions on platform zones beyond NS delegations for `*.heywegner.com`
through their own delegation role, and `terraform/domains` denies platform-
reserved names. Agent, MCP, and other application service roles are separate
from operator identity and receive no Route 53 permissions and no ability to
assume the delegation role unless the tenant deliberately grants it in its own
account.

Application authentication is separate from AWS operator identity. The API
Gateway module can validate JWT issuer and audience. A valid JWT establishes
identity; handlers must still enforce authorization, including ownership,
tenant membership, role or scope, and access to the requested record. Actions
that require human approval—such as marking an auto-expiring site
permanent—must be enforced by the application with a separate human-held
approval credential rather than an agent credential.

Cross-account Cognito integration is not part of the current onboarding model.
