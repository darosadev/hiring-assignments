# Terraform: ECR, GitHub Actions authentication, and EKS

This Terraform stack provisions the AWS infrastructure for the document service:

- A VPC across three availability zones with private node subnets, public subnets, and a single NAT gateway
- An EKS cluster with a managed node group of two `c7i-flex.large` nodes (AL2023)
- The EBS CSI driver addon with a scoped IRSA role so the `gp3` StorageClass can provision volumes
- Four Amazon ECR repositories: `dummy-service`, `doc-service`, `doc-prometheus`, `doc-grafana`
- Push-on-push image scanning and a lifecycle rule for untagged images
- The GitHub Actions OIDC identity provider (unless one already exists)
- An IAM role scoped to this repository and branches with permission to push to those repositories

Kubernetes workloads remain managed by the Helm chart in [`../charts/doc-stack`](../charts/doc-stack). Terraform does not create Deployments, Services, or PVCs.

## Files

| File | Purpose |
| --- | --- |
| `versions.tf` | Terraform and AWS provider constraints |
| `providers.tf` | AWS provider, default tags, and account/partition data sources |
| `variables.tf` | Region, GitHub repository, ECR, EKS, and node settings |
| `vpc.tf` | VPC, subnets, NAT gateway, and route tables |
| `eks.tf` | EKS cluster, managed node group, addons, and the EBS CSI IRSA role |
| `ecr.tf` | ECR repositories and lifecycle policies |
| `github-oidc.tf` | GitHub OIDC provider, trust policy, and ECR permissions |
| `outputs.tf` | Registry, cluster, role, and repository values |
| `terraform.tfvars.example` | Example variables file |

## Prerequisites

- Terraform 1.6 or newer
- AWS credentials with permission to manage VPC, EKS, EC2, ECR, IAM, and KMS
- The AWS CLI is not required by this stack, but is needed to write the EKS kubeconfig and verify resources

## Usage

From `sre/terraform`:

```sh
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars for your account, region, and GitHub repository

terraform init
terraform fmt -check -recursive
terraform validate
terraform plan
terraform apply
```

After apply, read the outputs:

```sh
terraform output
terraform output -raw github_actions_role_arn
terraform output -json ecr_repositories
```

Then configure the GitHub repository under **Settings → Secrets and variables → Actions → Variables**:

| Variable | Value |
| --- | --- |
| `AWS_REGION` | Value of the `aws_region` output |
| `AWS_ROLE_ARN` | Value of `github_actions_role_arn` |

The workflow at [`.github/workflows/build-push-images.yml`](../../.github/workflows/build-push-images.yml) uses these variables on pushes to the configured branches and manual runs.

## EKS cluster

The EKS stack creates:

| Resource | Detail |
| --- | --- |
| VPC | `${eks_cluster_name}-vpc`, three AZs, `/24` private and public subnets, one NAT gateway |
| Cluster | `${eks_cluster_name}`, Kubernetes `1.37`, public and private API endpoint, cluster-creator admin access |
| Node group | `default`, two `c7i-flex.large` on-demand nodes, AL2023, 20 GiB root volume, autoscaling 2–3 |
| Addons | `vpc-cni`, `coredns`, `kube-proxy`, `aws-ebs-csi-driver` |
| EBS CSI role | IRSA role `${eks_cluster_name}-ebs-csi-driver` with `AmazonEBSCSIDriverPolicy` |

After `terraform apply`, point `kubectl` at the cluster:

```sh
aws eks update-kubeconfig --region eu-west-1 --name doc-stack
kubectl get nodes
```

The IAM identity that ran `terraform apply` is the cluster creator and receives administrator access through an EKS access entry.

Additional IAM users or roles can be granted cluster-admin access by listing their ARNs in `eks_admin_principals`:

```hcl
eks_admin_principals = [
  "arn:aws:iam::058802515247:user/console-admin",
]
```

Terraform creates an access entry and associates `AmazonEKSAdminPolicy` with cluster scope. The AWS Console uses the IAM principal signed in to the browser, so that principal needs its own access entry; the cluster creator access entry does not apply to other users or to the root user.

The node group's IAM role includes `AmazonEC2ContainerRegistryReadOnly`, so nodes pull the ECR images without an image pull Secret.

Deploy the chart with the EKS values file from the repository root:

```sh
helm upgrade --install doc-stack ./sre/charts/doc-stack \
  --namespace doc-system \
  --create-namespace \
  -f ./sre/charts/doc-stack/values-eks.yaml \
  --wait --timeout 10m
```

`values-eks.yaml` points the four images at the ECR registry and enables the chart's `gp3` StorageClass. See the [chart README](../charts/doc-stack/README.md#deploy-to-eks) for the namespace and Grafana Secret setup and for pinning a build tag.

The `ecr_registry` output prints the registry host to use if you deploy to another account or region.

### Cost

This stack creates billable resources: the EKS control plane, two `c7i-flex.large` instances, a NAT gateway, EBS volumes for the node group and PVCs, and a KMS key for cluster encryption. Destroy the cluster when you are done.

Free-plan AWS accounts cannot launch `t3.medium` or other non-free-tier-eligible instance types. Use an eligible type such as `c7i-flex.large` (x86_64, 4 GiB), `t3.small` (2 GiB, tight for Prometheus), or `m7i-flex.large` (8 GiB). Do not use ARM types such as `t4g.*` unless you also switch the node AMI to ARM and rebuild images for `linux/arm64`.

## Existing OIDC provider

If the AWS account already has the GitHub Actions OIDC provider, set:

```hcl
create_github_oidc_provider = false
github_oidc_provider_arn    = "arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com"
```

## Immutable subject claims and branches

By default, the role trust policy allows:

```text
repo:<owner>/<repo>:ref:refs/heads/master
```

For repositories created after 15 July 2026, or repositories that opted into immutable subject claims, the OIDC subject includes numeric owner and repository IDs:

```text
repo:<owner>@<owner-id>/<repo>@<repo-id>:ref:refs/heads/master
```

Set `github_owner_id` and `github_repo_id` in `terraform.tfvars` for such repositories. Find the values with:

```sh
curl -s https://api.github.com/repos/<owner>/<repo> | jq '.owner.id, .id'
```

Then list the branches allowed to assume the role:

```hcl
github_owner_id = "18327168"
github_repo_id  = "1504326434"
github_branches = ["master", "feat/infra"]
```

Terraform generates one subject per branch. To provide explicit subjects instead, set `github_oidc_subjects`:

```hcl
github_oidc_subjects = [
  "repo:darosadev@18327168/hiring-assignments@1504326434:ref:refs/heads/master",
]
```

## Remote state

Local state is used by default for learning and individual use. Before sharing this stack or using it beyond a single machine, configure an S3 backend in `versions.tf` and create the bucket separately:

```hcl
terraform {
  backend "s3" {
    bucket       = "your-terraform-state-bucket"
    key          = "doc-stack/terraform.tfstate"
    region       = "eu-west-1"
    encrypt      = true
    use_lockfile = true
  }
}
```

`use_lockfile` requires Terraform 1.10 or newer. Never commit `terraform.tfstate` or `terraform.tfvars`.

## Destroy

```sh
terraform destroy
```

`terraform destroy` removes the EKS cluster, node group, VPC, IAM resources, and ECR repositories.

Before destroying, delete the Helm release and its PVCs so the EBS volumes are removed with them:

```sh
helm -n doc-system uninstall doc-stack
kubectl -n doc-system delete pvc prometheus-data grafana-data
```

ECR repositories that still contain images cannot be deleted unless they are emptied or `force_delete = true` is set on the repository resource. Do not destroy the OIDC provider if other workflows in the account depend on it.
