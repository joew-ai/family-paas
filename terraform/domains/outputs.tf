output "parent_domain_name" {
  description = "Platform-owned parent DNS name that holds tenant namespace delegations."
  value       = data.aws_route53_zone.heywegner.name
}

output "parent_zone_id" {
  description = "Hosted zone ID of the platform-owned parent domain."
  value       = data.aws_route53_zone.heywegner.zone_id
}

output "parent_name_servers" {
  description = "Authoritative name servers for the parent zone; verify registrar NS match before delegating tenants."
  value       = data.aws_route53_zone.heywegner.name_servers
}

output "reserved_record_names" {
  description = "Fully qualified platform-reserved names that tenant NS delegations cannot change."
  value       = local.reserved_record_names
}

output "tenant_dns_role_arns" {
  description = "Tenant ID to Route 53 NS delegation role ARN in the platform account."
  value       = { for tenant_id, role in aws_iam_role.tenant_dns : tenant_id => role.arn }
}
