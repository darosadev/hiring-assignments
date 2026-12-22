# Terraform: ECR, GitHub Actions authentication, and EKS

This Terraform stack provisions the AWS infrastructure for the document service:

- A VPC across three availability zones with private node subnets, public subnets, and a single NAT gateway
- An EKS cluster with a managed node group of two `c7i-flex.large` nodes (AL2023)
- The EBS CSI driver addon with a scoped IRSA role so the `gp3` StorageClass can provision volumes
- An IRSA role and IAM policy for the AWS Load Balancer Controller so an Ingress can create a public ALB
- Four Amazon ECR repositories: `dummy-service`, `doc-service`, `doc-prometheus`, `doc-grafana`
- Push-on-push image scanning and a lifecycle rule for untagged images
- The GitHub Actions OIDC identity provider (unless one already exists)
- An IAM role scoped to this repository and branches with permission to push to those repositories
- An IAM user `github-actions-deploy` with EKS cluster-admin access for the production deploy workflow (access key created manually and stored in GitHub secrets)

Kubernetes workloads remain managed by the Helm chart in [`../charts/doc-stack`](../charts/doc-stack). Terraform does not create Deployments, Services, or PVCs.

## Files

| File | Purpose |
| --- | --- |
| `versions.tf` | Terraform and AWS provider constraints |
| `providers.tf` | AWS provider, default tags, and account/partition data sources |
| `variables.tf` | Region, GitHub repository, ECR, EKS, and node settings |
| `vpc.tf` | VPC, subnets, NAT gateway, route tables, and ELB discovery tags |
| `eks.tf` | EKS cluster, managed node group, addons, and the EBS CSI IRSA role |
| `aws-load-balancer-controller.tf` | AWS Load Balancer Controller IAM policy and IRSA role |
| `aws-load-balancer-controller-iam-policy.json` | AWS-managed policy document required by the controller |
| `ecr.tf` | ECR repositories and lifecycle policies |
| `github-oidc.tf` | GitHub OIDC provider, trust policy, and ECR permissions |
| `github-deploy.tf` | IAM user, EKS policy, access entry, and cluster-admin policy for the deploy workflow |
| `outputs.tf` | Registry, cluster, role, deploy user, load balancer role, and repository values |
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

The workflow at [`.github/workflows/build-push-images.yml`](../../.github/workflows/build-push-images.yml) uses these variables on pushes to `master`, pull requests (build/test only), and manual runs from `master`.

## EKS cluster

The EKS stack creates:

| Resource | Detail |
| --- | --- |
| VPC | `${eks_cluster_name}-vpc`, three AZs, `/24` private and public subnets, one NAT gateway |
| Cluster | `${eks_cluster_name}`, Kubernetes `1.37`, public and private API endpoint, cluster-creator admin access |
| Node group | `default`, two `c7i-flex.large` on-demand nodes, AL2023, 20 GiB root volume, autoscaling 2–3 |
| Addons | `vpc-cni`, `coredns`, `kube-proxy`, `aws-ebs-csi-driver` |
| EBS CSI role | IRSA role `${eks_cluster_name}-ebs-csi-driver` with `AmazonEBSCSIDriverPolicy` |
| Load balancer controller role | IRSA role `${eks_cluster_name}-aws-load-balancer-controller` with the controller IAM policy |
| Subnet tags | Private and public subnets tagged for ELB discovery and `kubernetes.io/cluster/${eks_cluster_name}=shared` |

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

`values-eks.yaml` points the four images at the ECR registry, enables the chart's `gp3` StorageClass, configures Grafana for the `/grafana/` subpath, and enables a shared internet-facing ALB Ingress. Numeric document paths such as `/1` route to `doc-service`, `/grafana/` routes to Grafana, and non-`/grafana` paths such as `/health` and `/metrics` preserve the original `doc-service` behavior. Prometheus and `dummy-service` stay internal on ClusterIP Services. The AWS Load Balancer Controller must be installed (the deploy workflow installs it automatically; see below for the manual command). See the [chart README](../charts/doc-stack/README.md#deploy-to-eks) for the namespace and Grafana Secret setup and for pinning a build tag.

The `ecr_registry` output prints the registry host to use if you deploy to another account or region.

### GitHub Actions deploy pipeline

Terraform also creates the IAM user `github-actions-deploy` (configurable with `github_deploy_user_name`) and grants it cluster-admin through an EKS access entry. The deploy workflow does not use OIDC; it authenticates with an access key for this user stored in GitHub repository secrets.

After `terraform apply`, create an access key and add the GitHub repository secrets. Run this from a trusted terminal with the AWS CLI and GitHub CLI authenticated:

```sh
aws iam create-access-key \
  --user-name github-actions-deploy \
  --query 'AccessKey.[AccessKeyId,SecretAccessKey]' \
  --output text | {
    read -r key_id secret
    printf '%s' "$key_id" | gh secret set AWS_ACCESS_KEY_ID
    printf '%s' "$secret" | gh secret set AWS_SECRET_ACCESS_KEY
  }
```

Or create the access key in **IAM → Users → `github-actions-deploy` → Security credentials** and add both values under **GitHub → Settings → Secrets and variables → Actions → Secrets**.

Add the Grafana credentials as repository secrets as well:

```sh
printf '%s' 'admin' | gh secret set GRAFANA_ADMIN_USER
openssl rand -base64 24 | tr -d '\n' | gh secret set GRAFANA_ADMIN_PASSWORD
```

Repository **variables** used by the workflows:

| Variable | Value |
| --- | --- |
| `AWS_REGION` | `eu-west-1` (used by both workflows) |
| `AWS_ROLE_ARN` | `terraform output -raw github_actions_role_arn` (build workflow OIDC) |
| `EKS_CLUSTER_NAME` | Optional; defaults to `doc-stack` in the deploy workflow |

The workflow at [`.github/workflows/deploy-prod.yml`](../../.github/workflows/deploy-prod.yml) is triggered **manually only**:

- Open **Actions → Deploy to production → Run workflow** and enter a required `image_tag`, such as `master-202612221145`
- Installs or upgrades the AWS Load Balancer Controller (`3.8.0`) using the Terraform-created IRSA role
- Creates or updates the `doc-system` namespace and the `grafana-admin` Secret from `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD`
- Runs `helm upgrade --install` with that tag and `--atomic --wait`
- Waits for the public ALB hostname and verifies both backends at `http://<alb-hostname>/health` and `/1`, plus `http://<alb-hostname>/grafana/api/health`

`build-push-images.yml` remains separate and still builds/publishes images to ECR on pushes and manual runs; it does not deploy. Rotate the deploy IAM user's access key periodically.

To install the AWS Load Balancer Controller manually instead of through the workflow:

```sh
account_id="$(aws sts get-caller-identity --query Account --output text)"
vpc_id="$(aws eks describe-cluster --name doc-stack --query 'cluster.resourcesVpcConfig.vpcId' --output text)"
helm repo add eks https://aws.github.io/eks-charts --force-update
helm repo update eks
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --version 3.8.0 \
  --set clusterName=doc-stack \
  --set region=eu-west-1 \
  --set vpcId="$vpc_id" \
  --set-string "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=arn:aws:iam::${account_id}:role/doc-stack-aws-load-balancer-controller" \
  --wait --timeout 5m
```

### Cost

This stack creates billable resources: the EKS control plane, two `c7i-flex.large` instances, a NAT gateway, EBS volumes for the node group and PVCs, a KMS key for cluster encryption, and an internet-facing Application Load Balancer once the Ingress is deployed. Destroy the cluster when you are done.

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
github_branches = ["master"]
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

`terraform destroy` removes the EKS cluster, node group, VPC, IAM resources (including the deploy IAM user and its manually created access key, via `force_destroy = true`), and ECR repositories.

Before destroying, delete the Helm release and its PVCs so the EBS volumes are removed with them:

```sh
helm -n doc-system uninstall doc-stack
kubectl -n doc-system delete pvc prometheus-data grafana-data
```

ECR repositories that still contain images cannot be deleted unless they are emptied or `force_delete = true` is set on the repository resource. Do not destroy the OIDC provider if other workflows in the account depend on it.
