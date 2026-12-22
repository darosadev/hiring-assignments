output "aws_region" {
  description = "AWS region configured in this stack."
  value       = var.aws_region
}

output "github_actions_role_arn" {
  description = "Set this as the AWS_ROLE_ARN GitHub Actions repository variable."
  value       = aws_iam_role.github_actions.arn
}

output "github_oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC identity provider."
  value       = local.github_oidc_provider_arn
}

output "ecr_repositories" {
  description = "ECR repository names, URLs, and ARNs."
  value = {
    for name, repo in aws_ecr_repository.images : name => {
      url = repo.repository_url
      arn = repo.arn
    }
  }
}

output "ecr_registry" {
  description = "ECR registry host used by the EKS Helm values."
  value       = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
}

output "eks_cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "EKS cluster API endpoint."
  value       = module.eks.cluster_endpoint
}

output "eks_update_kubeconfig" {
  description = "Command that writes the EKS cluster into the local kubeconfig."
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}

output "eks_node_group_name" {
  description = "Managed node group name."
  value       = module.eks.eks_managed_node_groups["default"].node_group_id
}

output "github_deploy_user_name" {
  description = "IAM user for the GitHub Actions deploy workflow."
  value       = aws_iam_user.github_deploy.name
}

output "github_deploy_user_arn" {
  description = "ARN of the IAM user for the GitHub Actions deploy workflow."
  value       = aws_iam_user.github_deploy.arn
}

output "aws_load_balancer_controller_role_arn" {
  description = "IRSA role ARN for the AWS Load Balancer Controller."
  value       = aws_iam_role.aws_load_balancer_controller.arn
}
