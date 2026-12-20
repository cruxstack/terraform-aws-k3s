# ============================================================ infastructure ===

output "kubeconfg_ssm_parameter" {
  description = "Name of the SSM parameter that holds the kubeconfig."
  value       = module.this.enabled ? "${local.ssm_param_namespace}/server/kubeconfig" : ""
}

output "eip_public_ips" {
  description = "Public IPs of the servers' Elastic IPs (empty unless `eip_enabled`)."
  value       = local.eip_enabled ? aws_eip.this[*].public_ip : []
}

output "oidc_provider_arn" {
  description = "ARN of the IAM OIDC provider."
  value       = local.oidc_provider_arn

}
output "oidc_issuer_host" {
  description = "OIDC issuer host."
  value       = local.oidc_issuer_host
}

output "oidc_issuer_url" {
  description = "OIDC issuer URL."
  value       = local.oidc_issuer_url
}

output "oidc_test_iam_role_arn" {
  description = "ARN of the IRSA test role (empty unless `test_assets_enabled`)."
  value       = module.oidc_test.iam_role_arn
}

output "oidc_test_kube_manifest" {
  description = "Manifest for a pod that tests IRSA with the test role."
  value       = module.oidc_test.kube_manifest
}

output "security_group_id" {
  description = "ID of the security group shared by all nodes."
  value       = module.security_group.id
}

output "security_group_name" {
  description = "Name of the security group shared by all nodes."
  value       = module.security_group.name
}

