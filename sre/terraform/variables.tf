variable "aws_region" {
  description = "AWS region for ECR repositories and IAM resources."
  type        = string
  default     = "eu-west-1"
}

variable "project_name" {
  description = "Project name applied as a default AWS tag."
  type        = string
  default     = "doc-stack"
}

variable "github_owner" {
  description = "GitHub user or organization that owns the repository."
  type        = string
  default     = "darosadev"
}

variable "github_repo" {
  description = "GitHub repository name allowed to assume the publish role."
  type        = string
  default     = "hiring-assignments"
}

variable "github_owner_id" {
  description = "Optional numeric GitHub owner ID for immutable subject claims."
  type        = string
  default     = ""
}

variable "github_repo_id" {
  description = "Optional numeric GitHub repository ID for immutable subject claims."
  type        = string
  default     = ""
}

variable "github_branches" {
  description = "Branches allowed to assume the publish role."
  type        = list(string)
  default     = ["master"]

  validation {
    condition     = length(var.github_branches) > 0
    error_message = "Provide at least one GitHub branch."
  }
}

variable "github_oidc_subjects" {
  description = "Optional explicit OIDC sub claims. When empty, subjects are derived from the repository and branches."
  type        = list(string)
  default     = []
}

variable "create_github_oidc_provider" {
  description = "Create the GitHub Actions OIDC identity provider. Set to false if the account already has it."
  type        = bool
  default     = true
}

variable "github_oidc_provider_arn" {
  description = "Existing GitHub OIDC provider ARN when create_github_oidc_provider is false."
  type        = string
  default     = ""
}

variable "github_actions_role_name" {
  description = "Name of the IAM role assumed by GitHub Actions."
  type        = string
  default     = "github-actions-images"
}

variable "ecr_repository_names" {
  description = "ECR repositories to create, one per published image."
  type        = list(string)
  default = [
    "dummy-service",
    "doc-service",
    "doc-prometheus",
    "doc-grafana",
  ]

  validation {
    condition     = length(var.ecr_repository_names) > 0
    error_message = "Provide at least one ECR repository name."
  }
}

variable "ecr_image_tag_mutability" {
  description = "ECR tag mutability. MUTABLE allows the workflow's latest tag to move."
  type        = string
  default     = "MUTABLE"

  validation {
    condition     = contains(["MUTABLE", "IMMUTABLE"], var.ecr_image_tag_mutability)
    error_message = "ecr_image_tag_mutability must be MUTABLE or IMMUTABLE."
  }
}

variable "ecr_untagged_image_retention_days" {
  description = "Days after which untagged images expire."
  type        = number
  default     = 14

  validation {
    condition     = var.ecr_untagged_image_retention_days >= 1
    error_message = "ecr_untagged_image_retention_days must be at least 1."
  }
}

variable "eks_cluster_name" {
  description = "Name of the EKS cluster."
  type        = string
  default     = "doc-stack"
}

variable "kubernetes_version" {
  description = "Kubernetes version for the EKS cluster."
  type        = string
  default     = "1.37"
}

variable "vpc_cidr" {
  description = "CIDR block for the EKS VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "eks_availability_zone_count" {
  description = "Number of availability zones used for the VPC and node group."
  type        = number
  default     = 3

  validation {
    condition     = var.eks_availability_zone_count >= 2 && var.eks_availability_zone_count <= 4
    error_message = "eks_availability_zone_count must be between 2 and 4."
  }
}

variable "eks_node_instance_types" {
  description = "Instance types for the managed node group. Must be free-tier eligible on Free-plan AWS accounts; t3.medium is not."
  type        = list(string)
  default     = ["c7i-flex.large"]

  validation {
    condition     = length(var.eks_node_instance_types) > 0
    error_message = "Provide at least one instance type."
  }
}

variable "eks_node_desired_size" {
  description = "Desired number of worker nodes."
  type        = number
  default     = 2
}

variable "eks_node_min_size" {
  description = "Minimum number of worker nodes."
  type        = number
  default     = 2
}

variable "eks_node_max_size" {
  description = "Maximum number of worker nodes."
  type        = number
  default     = 3
}

variable "eks_node_disk_size" {
  description = "Root volume size in GiB for each worker node."
  type        = number
  default     = 20
}

variable "eks_admin_principals" {
  description = "Additional IAM principal ARNs (users or roles) to grant cluster-admin access through EKS access entries."
  type        = list(string)
  default     = []
}

variable "github_deploy_user_name" {
  description = "IAM user used by the GitHub Actions deploy workflow. Create its access key manually and store it in GitHub secrets."
  type        = string
  default     = "github-actions-deploy"
}
