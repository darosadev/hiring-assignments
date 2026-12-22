resource "aws_iam_user" "github_deploy" {
  name          = var.github_deploy_user_name
  force_destroy = true
}

data "aws_iam_policy_document" "github_deploy_eks" {
  statement {
    sid       = "EksClusterAccess"
    effect    = "Allow"
    actions   = ["eks:DescribeCluster", "eks:AccessKubernetesApi"]
    resources = [module.eks.cluster_arn]
  }
}

resource "aws_iam_user_policy" "github_deploy_eks" {
  # Matches the inline policy name already attached to the IAM user so it can
  # be imported into Terraform without replacing the existing policy.
  name   = "EKS-Publish"
  user   = aws_iam_user.github_deploy.name
  policy = data.aws_iam_policy_document.github_deploy_eks.json
}

resource "aws_eks_access_entry" "github_deploy" {
  cluster_name  = module.eks.cluster_name
  principal_arn = aws_iam_user.github_deploy.arn
  type          = "STANDARD"
}

resource "aws_eks_access_policy_association" "github_deploy" {
  cluster_name  = module.eks.cluster_name
  principal_arn = aws_eks_access_entry.github_deploy.principal_arn
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}
